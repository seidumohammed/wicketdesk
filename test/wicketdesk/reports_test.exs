Code.require_file("../../priv/repo/sample_history.ex", __DIR__)

defmodule Wicketdesk.ReportsTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Assignments, Chats, Companies, CSV, LocalTime, Reports, SampleHistory}
  alias Wicketdesk.Chats.{Event, Message, Rating}

  # The figures again, counted one row at a time without any SQL. It shares
  # no code with the reports, so a mistake in one shows as a difference.
  defmodule ByHand do
    def visits(company, period) do
      messages = rows(Message, company)
      events = rows(Event, company)
      ratings = rows(Rating, company)

      for {chat_id, events} <- events, visit <- split(Enum.sort_by(events, & &1.version)) do
        next = visit.next
        start = Enum.find(messages[chat_id], &(&1.seq == visit.first.seq))

        said =
          Enum.filter(messages[chat_id], fn m ->
            m.seq >= start.seq and (next == nil or m.seq < next.seq)
          end)

        reply =
          said |> Enum.filter(&(&1.sender == :staff)) |> Enum.min_by(& &1.seq, fn -> nil end)

        given = Enum.find(visit.moves, &(&1.kind in [:assigned, :taken]))
        last = List.last(visit.moves)
        closed = if last.kind == :closed, do: last
        versions = Enum.map(visit.moves, & &1.version)
        rating = Enum.find(ratings[chat_id] || [], &(&1.version in versions))

        %{
          chat_id: chat_id,
          start: start.inserted_at,
          date:
            start.inserted_at |> DateTime.shift_zone!(company.time_zone) |> DateTime.to_date(),
          while_closed: visit.first.while_closed,
          given: given && seconds(start, given),
          reply: reply && seconds(start, reply),
          replied_by: reply && reply.user_id,
          closed_by: closed && closed.by_id,
          closed?: closed != nil,
          rating: rating,
          said: said
        }
      end
      |> Enum.filter(&(&1.date in Date.range(period.from, period.to)))
    end

    defp rows(schema, company) do
      schema
      |> Wicketdesk.Repo.all()
      |> Enum.filter(&(&1.company_id == company.id))
      |> Enum.group_by(& &1.chat_id)
    end

    # Cuts the moves of a chat before each time it joined the queue.
    defp split(events) do
      visits =
        Enum.chunk_while(
          events,
          [],
          fn
            %{kind: :queued} = event, [] -> {:cont, [event]}
            %{kind: :queued} = event, moves -> {:cont, Enum.reverse(moves), [event]}
            event, moves -> {:cont, [event | moves]}
          end,
          &{:cont, Enum.reverse(&1), []}
        )

      for {[first | _] = moves, n} <- Enum.with_index(visits) do
        %{first: first, moves: moves, next: visits |> Enum.at(n + 1, []) |> List.first()}
      end
    end

    defp seconds(from, to),
      do: DateTime.diff(to.inserted_at, from.inserted_at, :microsecond) / 1.0e6

    def open_only(visits, key), do: for(v <- visits, not v.while_closed, v[key], do: v[key])

    def share([], _part), do: nil

    def share(values, part) do
      values = Enum.sort(values)
      place = part * (length(values) - 1)
      below = Enum.at(values, floor(place))
      above = Enum.at(values, ceil(place))
      below + (above - below) * (place - floor(place))
    end
  end

  defp same(nil, nil), do: true
  defp same(a, b) when is_number(a) and is_number(b), do: abs(a - b) < 0.001
  defp same(_, _), do: false

  defp count(list, fun), do: Enum.count(list, fun)

  describe "the figures match a separate count of the raw rows" do
    # Both zones change their clocks in these periods.
    for {zone, from, to} <- [
          {"Europe/London", ~D[2026-10-01], ~D[2026-10-31]},
          {"America/New_York", ~D[2026-02-20], ~D[2026-04-20]},
          {"Pacific/Auckland", ~D[2026-03-28], ~D[2026-04-10]}
        ] do
      test "in #{zone}" do
        owner = owner_fixture()
        {:ok, company} = Companies.update_company(scope(owner), %{"time_zone" => unquote(zone)})
        staff = scope(%{owner | company: company})
        ids = [owner.id | for(_ <- 1..3, do: staff_fixture(company, :agent).id)]
        period = %{from: unquote(Macro.escape(from)), to: unquote(Macro.escape(to))}

        # Another company, whose chats must never be counted.
        other = owner_fixture()
        other_ids = [other.id, staff_fixture(other.company, :agent).id]

        for {company, ids, count} <- [{company, ids, 250}, {other.company, other_ids, 20}] do
          SampleHistory.add(
            company,
            ids,
            count,
            LocalTime.at(Date.add(period.from, -4), ~T[00:00:00], "Etc/UTC"),
            LocalTime.at(Date.add(period.to, 4), ~T[00:00:00], "Etc/UTC"),
            unfinished: true
          )
        end

        visits = ByHand.visits(company, period)
        assert length(visits) > 100

        totals = Reports.totals(staff, period)
        assert totals.visits == length(visits)
        assert totals.while_closed == count(visits, & &1.while_closed)
        assert totals.answered == count(visits, & &1.reply)
        assert totals.closed == count(visits, & &1.closed?)
        assert totals.unanswered == count(visits, &(!&1.reply and !&1.closed?))
        assert totals.rated == count(visits, & &1.rating)
        assert totals.good == count(visits, &(&1.rating && &1.rating.good))
        assert totals.unanswered > 0 and totals.while_closed > 0 and totals.rated > totals.good

        replies = ByHand.open_only(visits, :reply)
        assert same(totals.first_reply, ByHand.share(replies, 0.5))
        assert same(totals.slow_reply, ByHand.share(replies, 0.9))
        assert same(totals.given, ByHand.share(ByHand.open_only(visits, :given), 0.5))

        {step, points} = Reports.over_time(staff, period)
        first_day = fn date -> if step == :week, do: Date.beginning_of_week(date), else: date end
        by_date = Enum.group_by(visits, &first_day.(&1.date))
        assert Enum.sum_by(points, & &1.visits) == length(visits)

        for point <- points do
          visits = by_date[point.date] || []
          assert point.visits == length(visits)
          assert same(point.first_reply, ByHand.share(ByHand.open_only(visits, :reply), 0.5))
        end

        people = Reports.people(staff, period)
        assert Enum.sort(Enum.map(people, & &1.id)) == Enum.sort(ids)

        for person <- people do
          first = Enum.filter(visits, &(&1.replied_by == person.id))
          rated = for v <- visits, v.rating && v.rating.user_id == person.id, do: v.rating
          sent = for v <- visits, m <- v.said, m.user_id == person.id, do: m
          assert person.replies == length(sent)
          assert person.first_replies == length(first)
          assert same(person.first_reply, ByHand.share(ByHand.open_only(first, :reply), 0.5))
          assert person.closed == count(visits, &(&1.closed_by == person.id))
          assert person.rated == length(rated)
          assert person.good == count(rated, & &1.good)
        end

        rows = Reports.visits(staff, period)

        assert Enum.sort(for r <- rows, do: {r.chat_id, r.started_at, r.messages}) ==
                 Enum.sort(for v <- visits, do: {v.chat_id, v.start, length(v.said)})
      end
    end
  end

  describe "real chats, through the app" do
    setup do
      owner = owner_fixture()
      %{owner: owner, staff: scope(owner), today: Reports.last_days(Date.utc_today(), 2)}
    end

    test "opening a closed chat again is a second visit", ctx do
      customer = customer_fixture(ctx.owner.company)
      chat = taken_chat_fixture(customer, ctx.staff)
      {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Hi"))
      {:ok, chat} = Assignments.close(ctx.staff, chat)
      {:ok, _} = Chats.rate(customer, chat.version, %{good: true, comment: " Kind "})
      {:ok, _} = Chats.send_from_customer(customer, text("One more thing"))

      totals = Reports.totals(ctx.staff, ctx.today)
      assert %{visits: 2, answered: 1, closed: 1, unanswered: 1, rated: 1, good: 1} = totals
      assert [%{comment: "Kind", good: true}] = Reports.comments(ctx.staff, ctx.today)
      assert [%{replies: 1, closed: 1, good: 1}] = Reports.people(ctx.staff, ctx.today)
    end

    test "customers who write while the company is closed do not count in the times", ctx do
      # Open for one minute, two days from now.
      day = Date.utc_today() |> Date.add(2) |> Date.day_of_week()
      days = %{to_string(day) => %{"open" => "true", "from" => "10:00", "to" => "10:01"}}
      {:ok, _} = Companies.update_hours(ctx.staff, %{"limited" => "true", "days" => days})

      chat = taken_chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)
      {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Good morning"))
      totals = Reports.totals(ctx.staff, ctx.today)
      assert %{visits: 1, while_closed: 1, answered: 1, first_reply: nil, given: nil} = totals
    end

    test "the live view knows the queue and what each person has", ctx do
      taken_chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)
      waiting = chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)
      other = owner_fixture()
      chat_fixture(customer_fixture(other.company), scope(other))

      now = Reports.now(ctx.staff)
      assert now.queued == 1
      assert Enum.map(now.queue, & &1.id) == [waiting.id]
      assert [%{held: 1, waiting: 1, oldest: %DateTime{}}] = now.people
    end

    test "agents get nothing", ctx do
      agent = scope(staff_fixture(ctx.owner.company, :agent))

      for read <- [
            fn -> Reports.totals(agent, ctx.today) end,
            fn -> Reports.visits(agent, ctx.today) end,
            fn -> Reports.now(agent) end
          ],
          do: assert_raise(MatchError, read)
    end
  end

  describe "period/2" do
    setup do: %{staff: scope(owner_fixture())}

    test "is the last 7 days unless the address says otherwise", %{staff: staff} do
      usual = Reports.last_days(Date.utc_today(), 7)

      for params <- [
            %{},
            %{"from" => "2026-01-05"},
            %{"from" => "x", "to" => "2026-01-05"},
            %{"from" => "2026-01-06", "to" => "2026-01-05"},
            %{"from" => ["2026-01-05"], "to" => %{}},
            %{"from" => "-9999-01-01", "to" => "2026-01-05"}
          ],
          do: assert(Reports.period(staff, params) == usual)
    end

    test "stops at today and at a year", %{staff: staff} do
      today = Date.utc_today()
      future = %{"from" => "2099-01-01", "to" => "2099-02-01"}
      assert Reports.period(staff, future) == %{from: today, to: today}

      long = Reports.period(staff, %{"from" => "2001-01-01", "to" => "2026-01-01"})
      assert Date.diff(long.to, long.from) + 1 == Reports.longest_days()
    end
  end

  test "text from strangers cannot run as a formula in a spreadsheet" do
    csv = [["=1+1", "+44", "-5", "@x", "\t=1", " =1", "plain", ~s(a "b", c), nil, -5, "a\nb"]]

    assert IO.iodata_to_binary(CSV.encode(csv)) ==
             "\uFEFF'=1+1,'+44,'-5,'@x,'\t=1,' =1,plain,\"a \"\"b\"\", c\",,-5,\"a\nb\"\r\n"
  end
end
