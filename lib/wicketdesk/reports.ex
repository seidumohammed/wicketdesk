defmodule Wicketdesk.Reports do
  @moduledoc """
  Figures for owners and managers.

  Everything is counted in visits. A visit starts when a customer writes for
  the first time, or writes in a closed chat, and lasts until their next
  visit. All figures of a visit belong to the day it started, so the parts of
  a report always add up.

  A first reply is the first message from staff in a visit. Visits that
  started while the company was closed are counted, but left out of the times.
  Otherwise a message left at night would look like a slow team.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Roles, Scope, User}
  alias Wicketdesk.Chats.Chat
  alias Wicketdesk.{LocalTime, Repo}

  @longest_days 366
  # A longer report shows weeks, because the bars for days would be too thin.
  @most_daily 45

  def longest_days, do: @longest_days

  ## The days a report covers

  @doc """
  Reads the first and last day from a page address.

  Without them, or with a mistake, it is the last 7 days.
  """
  def period(%Scope{company: company}, params) do
    today = LocalTime.today(company.time_zone)

    with {:ok, from} <- parse_date(params["from"]),
         {:ok, to} <- parse_date(params["to"]),
         true <- from.year >= 2000 and Date.compare(from, to) != :gt do
      to = Enum.min([to, today], Date)
      earliest = Date.add(to, 1 - @longest_days)
      from = Enum.max([Enum.min([from, to], Date), earliest], Date)
      %{from: from, to: to}
    else
      _ -> last_days(today, 7)
    end
  end

  def last_days(today, count), do: %{from: Date.add(today, 1 - count), to: today}

  @doc "The period for a page address."
  def to_params(period), do: [from: to_string(period.from), to: to_string(period.to)]

  defp parse_date(text) when is_binary(text), do: Date.from_iso8601(text)
  defp parse_date(_), do: :error

  ## The visits

  # $1 is the company, and the period is from $2 up to but not including $3.
  # `next_version` and `next_seq` mark where the next visit starts.
  @visits """
  WITH starts AS (
    SELECT e.chat_id, e.version, e.seq, e.while_closed, m.inserted_at AS started_at,
           lead(e.version, 1, 2147483647) OVER visit AS next_version,
           lead(e.seq, 1, 2147483647) OVER visit AS next_seq
    FROM chat_events AS e
    JOIN messages AS m ON m.chat_id = e.chat_id AND m.seq = e.seq
    WHERE e.company_id = $1 AND e.kind = 'queued' AND m.inserted_at >= $2
    WINDOW visit AS (PARTITION BY e.chat_id ORDER BY e.version)
  ),
  visits AS (
    SELECT s.*, given.at AS given_at, reply.at AS replied_at, reply.user_id AS replied_by,
           CASE WHEN latest.kind = 'closed' THEN latest.at END AS closed_at,
           CASE WHEN latest.kind = 'closed' THEN latest.by_id END AS closed_by,
           rating.good, rating.comment, rating.user_id AS rated_user,
           extract(epoch FROM given.at - s.started_at)::float8 AS given_after,
           extract(epoch FROM reply.at - s.started_at)::float8 AS replied_after
    FROM starts AS s
    LEFT JOIN LATERAL (
      SELECT e.inserted_at AS at FROM chat_events AS e
      WHERE e.chat_id = s.chat_id AND e.version > s.version AND e.version < s.next_version
        AND e.kind IN ('assigned', 'taken')
      ORDER BY e.version LIMIT 1
    ) AS given ON true
    LEFT JOIN LATERAL (
      SELECT m.inserted_at AS at, m.user_id FROM messages AS m
      WHERE m.chat_id = s.chat_id AND m.seq > s.seq AND m.seq < s.next_seq
        AND m.sender = 'staff'
      ORDER BY m.seq LIMIT 1
    ) AS reply ON true
    LEFT JOIN LATERAL (
      SELECT e.kind, e.inserted_at AS at, e.by_id FROM chat_events AS e
      WHERE e.chat_id = s.chat_id AND e.version >= s.version AND e.version < s.next_version
      ORDER BY e.version DESC LIMIT 1
    ) AS latest ON true
    LEFT JOIN LATERAL (
      SELECT r.good, r.comment, r.user_id FROM chat_ratings AS r
      WHERE r.chat_id = s.chat_id AND r.version > s.version AND r.version < s.next_version
      ORDER BY r.version DESC LIMIT 1
    ) AS rating ON true
    WHERE s.started_at < $3
  )
  """

  @median "percentile_cont(0.5) WITHIN GROUP (ORDER BY replied_after) FILTER (WHERE NOT while_closed)"

  @doc "The figures for the whole period. Times are in seconds, or nil without any."
  def totals(scope, period) do
    [totals] =
      query(scope, period, """
      SELECT count(*) AS visits,
             count(*) FILTER (WHERE while_closed) AS while_closed,
             count(replied_at) AS answered,
             count(*) FILTER (WHERE replied_at IS NULL AND closed_at IS NULL) AS unanswered,
             count(closed_at) AS closed,
             #{@median} AS first_reply,
             percentile_cont(0.9) WITHIN GROUP (ORDER BY replied_after)
               FILTER (WHERE NOT while_closed) AS slow_reply,
             percentile_cont(0.5) WITHIN GROUP (ORDER BY given_after)
               FILTER (WHERE NOT while_closed) AS given,
             count(good) AS rated,
             count(*) FILTER (WHERE good) AS good
      FROM visits
      """)

    totals
  end

  @doc """
  Visits and first replies for each day, or each week in a long period.

  Returns `{:day | :week, [%{date, visits, first_reply}]}`. Days without
  visits are included.
  """
  def over_time(%Scope{company: company} = scope, period) do
    step = if Date.diff(period.to, period.from) < @most_daily, do: :day, else: :week

    found =
      scope
      |> query(
        period,
        """
        SELECT date_trunc($4, started_at AT TIME ZONE 'UTC' AT TIME ZONE $5)::date AS date,
               count(*) AS visits, #{@median} AS first_reply
        FROM visits GROUP BY 1
        """,
        [to_string(step), company.time_zone]
      )
      |> Map.new(&{&1.date, &1})

    first = if step == :week, do: Date.beginning_of_week(period.from), else: period.from
    days = Date.range(first, period.to, if(step == :week, do: 7, else: 1))
    {step, for(date <- days, do: found[date] || %{date: date, visits: 0, first_reply: nil})}
  end

  @doc """
  What each person did in these visits.

  Someone whose account is off is shown only if they did something.
  """
  def people(scope, period) do
    query(scope, period, """
    , replies AS (
      SELECT m.user_id, count(*) AS replies FROM visits AS v
      JOIN messages AS m ON m.chat_id = v.chat_id AND m.seq > v.seq AND m.seq < v.next_seq
      WHERE m.sender = 'staff' GROUP BY 1
    ),
    firsts AS (
      SELECT replied_by AS user_id, count(*) AS first_replies, #{@median} AS first_reply
      FROM visits WHERE replied_by IS NOT NULL GROUP BY 1
    ),
    closes AS (SELECT closed_by AS user_id, count(*) AS closed FROM visits
               WHERE closed_by IS NOT NULL GROUP BY 1),
    ratings AS (
      SELECT rated_user AS user_id, count(*) AS rated, count(*) FILTER (WHERE good) AS good
      FROM visits WHERE good IS NOT NULL GROUP BY 1
    )
    SELECT u.id, u.name, u.deactivated_at IS NOT NULL AS off,
           coalesce(replies, 0) AS replies, coalesce(first_replies, 0) AS first_replies,
           first_reply, coalesce(closed, 0) AS closed,
           coalesce(rated, 0) AS rated, coalesce(good, 0) AS good
    FROM users AS u
    LEFT JOIN replies ON replies.user_id = u.id
    LEFT JOIN firsts ON firsts.user_id = u.id
    LEFT JOIN closes ON closes.user_id = u.id
    LEFT JOIN ratings ON ratings.user_id = u.id
    WHERE u.company_id = $1
      AND (u.deactivated_at IS NULL OR coalesce(replies, closed, rated) IS NOT NULL)
    ORDER BY replies DESC, u.name, u.id
    """)
  end

  @doc "One row for each visit, oldest first, for the download."
  def visits(scope, period) do
    query(scope, period, """
    SELECT v.chat_id, c.customer_name, c.tags, v.started_at, v.while_closed,
           v.given_after, v.replied_after, first.name AS replied_by,
           v.closed_at, closer.name AS closed_by, v.good, v.comment,
           (SELECT count(*) FROM messages AS m
            WHERE m.chat_id = v.chat_id AND m.seq >= v.seq AND m.seq < v.next_seq) AS messages
    FROM visits AS v
    JOIN chats AS c ON c.id = v.chat_id
    LEFT JOIN users AS first ON first.id = v.replied_by
    LEFT JOIN users AS closer ON closer.id = v.closed_by
    ORDER BY v.started_at, v.chat_id
    """)
  end

  @doc "The newest ratings with a comment, for visits in the period."
  def comments(scope, period) do
    query(scope, period, """
    SELECT v.chat_id, c.customer_name, v.good, v.comment, v.started_at, u.name AS person
    FROM visits AS v
    JOIN chats AS c ON c.id = v.chat_id
    LEFT JOIN users AS u ON u.id = v.rated_user
    WHERE v.comment IS NOT NULL
    ORDER BY v.started_at DESC, v.chat_id LIMIT 20
    """)
  end

  defp query(%Scope{company: company, user: user}, period, sql, more \\ []) do
    true = Roles.can_see_reports?(user.role)
    zone = company.time_zone
    from = LocalTime.at(period.from, ~T[00:00:00], zone)
    to = LocalTime.at(Date.add(period.to, 1), ~T[00:00:00], zone)

    # `log: false` keeps comments from customers out of the logs.
    %{columns: columns, rows: rows} =
      Repo.query!(@visits <> sql, [company.id, from, to | more], log: false)

    keys = Enum.map(columns, &String.to_atom/1)
    for row <- rows, do: keys |> Enum.zip(row) |> Map.new(&utc/1)
  end

  # Raw queries give times without a zone. They are all in UTC.
  defp utc({key, %NaiveDateTime{} = time}), do: {key, DateTime.from_naive!(time, "Etc/UTC")}
  defp utc(pair), do: pair

  ## Right now

  @doc """
  The queue and what each person has at this moment.

  Who is online is not known here. See `Wicketdesk.Presence`.
  """
  def now(%Scope{company: company, user: user}) do
    true = Roles.can_see_reports?(user.role)
    queued = from c in Chat, where: c.company_id == ^company.id and c.status == :queued

    people =
      from u in User,
        left_join: c in Chat,
        on: c.agent_id == u.id and c.status == :assigned,
        where: u.company_id == ^company.id and is_nil(u.deactivated_at),
        group_by: u.id,
        order_by: [u.name, u.id],
        select: %{
          id: u.id,
          name: u.name,
          accepting?: u.accepting_chats,
          away_deadline: u.away_deadline,
          held: count(c.id),
          waiting: count(c.waiting_since),
          oldest: min(c.waiting_since)
        }

    %{
      queue: Repo.all(from c in queued, order_by: [c.queued_at, c.id], limit: 50),
      queued: Repo.aggregate(queued, :count),
      people: Repo.all(people)
    }
  end
end
