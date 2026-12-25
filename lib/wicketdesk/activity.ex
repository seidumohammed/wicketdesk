defmodule Wicketdesk.Activity do
  @moduledoc """
  The log of what staff did: moves of chats, and changes to the company.

  An action is written in the same transaction as the change it describes, so
  neither can exist without the other. Nothing in the app edits the log.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Roles, Scope, User}
  alias Wicketdesk.Activity.Action
  alias Wicketdesk.Chats.Event
  alias Wicketdesk.Repo

  @page 50

  @doc "Writes one action. Call it inside the transaction of the change."
  def record!(%User{} = user, kind, opts \\ []) do
    Repo.insert!(%Action{
      company_id: user.company_id,
      user_id: user.id,
      kind: kind,
      target_id: opts[:target_id],
      detail: opts[:detail] && String.slice(opts[:detail], 0, 255)
    })
  end

  @doc """
  One page of the log, newest first, as `{entries, more?}`.

  `:user_id` keeps what one person did or was given. `:before` is the last
  entry of the page above, as `cursor/1` gives it.
  """
  def list(%Scope{company: company, user: %{role: role}}, opts \\ []) do
    true = Roles.can_see_reports?(role)

    # Joining the queue is something customers do.
    moves = from e in Event, where: e.kind != :queued, preload: [:agent, :by, :chat]
    actions = from a in Action, preload: [:user, :target]

    {moves, actions} =
      if id = opts[:user_id] do
        {where(moves, [e], e.agent_id == ^id or e.by_id == ^id),
         where(actions, [a], a.user_id == ^id or a.target_id == ^id)}
      else
        {moves, actions}
      end

    # At one moment, moves come before actions, and higher IDs come first.
    entries =
      (page(moves, 1, company, opts[:before]) ++ page(actions, 0, company, opts[:before]))
      |> Enum.sort_by(&position/1, :desc)

    {Enum.take(entries, @page), length(entries) > @page}
  end

  defp page(query, rank, company, before) do
    query =
      from e in query,
        where: e.company_id == ^company.id,
        order_by: [desc: e.inserted_at, desc: e.id],
        limit: @page + 1

    query =
      case before do
        nil ->
          query

        {time, ^rank, id} ->
          where(query, [e], e.inserted_at < ^time or (e.inserted_at == ^time and e.id < ^id))

        {time, other, _id} when other > rank ->
          where(query, [e], e.inserted_at <= ^time)

        {time, _lower, _id} ->
          where(query, [e], e.inserted_at < ^time)
      end

    Repo.all(query)
  end

  defp position(entry),
    do: {DateTime.to_unix(entry.inserted_at, :microsecond), rank(entry), entry.id}

  defp rank(%Event{}), do: 1
  defp rank(%Action{}), do: 0

  @doc "An entry's place in the log, as text for a link."
  def cursor(entry), do: entry |> position() |> Tuple.to_list() |> Enum.join("-")

  @doc "Reads the text of `cursor/1`. Anything else gives nil."
  def parse_cursor(text) when is_binary(text) do
    with [_, time, rank, id] <- Regex.run(~r/\A(\d{1,16})-([01])-(\d{1,18})\z/, text),
         {:ok, time} <- DateTime.from_unix(String.to_integer(time), :microsecond) do
      {time, String.to_integer(rank), String.to_integer(id)}
    else
      _ -> nil
    end
  end

  def parse_cursor(_), do: nil
end
