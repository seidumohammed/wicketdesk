defmodule Wicketdesk.Assignments do
  @moduledoc """
  Who has which chat.

  A chat is waiting, held by one person, or closed. The rules:

    * Every move locks the chat, then the person who gets it, always in that
      order. Two people who want one chat go one after the other.
    * Every move raises the chat's version. A request that carries an old
      version is refused, because the person decided on what they saw.
    * The limit is counted while the person is locked, so two chats arriving
      together cannot both take the last place.
    * Every move is written to the history in the same transaction.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Scope, User}
  alias Wicketdesk.Assignments.Router
  alias Wicketdesk.{Chats, Companies, Repo}
  alias Wicketdesk.Chats.{Chat, Event}
  alias Wicketdesk.Companies.Company

  ## By hand

  @doc """
  Takes a chat from the queue, from a colleague, or back from the closed ones.

  Returns `{:error, :changed}` if it moved since the caller saw it, and
  `{:error, :full}` if the caller has no room.
  """
  def take(%Scope{user: user, company: company}, %Chat{} = seen) do
    move(company.id, seen, fn chat ->
      with :ok <- check(chat.agent_id != user.id, :changed),
           {:ok, user} <- lock_user(company.id, user.id),
           :ok <- check_room(user) do
        give(chat, user, :taken, user.id)
      end
    end)
  end

  @doc "Takes the customer who has waited longest."
  def take_next(%Scope{company: company} = scope) do
    case next_chat(company.id) do
      nil ->
        {:error, :nobody_waiting}

      chat ->
        # A colleague was faster, so try the one behind.
        with {:error, :changed} <- take(scope, chat), do: take_next(scope)
    end
  end

  @doc "Closes a chat that the caller has. A new message opens it again."
  def close(%Scope{user: user, company: company}, %Chat{} = seen) do
    result =
      move(company.id, seen, fn chat ->
        with :ok <- check(chat.agent_id == user.id, :changed) do
          update(chat, :closed, user.id,
            status: :closed,
            agent_id: nil,
            queued_at: nil,
            waiting_since: nil
          )
        end
      end)

    # Closing one makes room for the next.
    with {:ok, _} <- result, do: Router.notify(company.id)
    result
  end

  @doc "Says whether the caller wants new chats. The ones they have stay."
  def set_accepting(%Scope{user: user, company: company}, accepting?)
      when is_boolean(accepting?) do
    Repo.update_all(from(u in User, where: u.id == ^user.id and u.company_id == ^company.id),
      set: [accepting_chats: accepting?]
    )

    Companies.announce(company.id)
    if accepting?, do: Router.notify(company.id)
    :ok
  end

  @doc "The caller's own switch and their company's limit, as they are now."
  def settings(%Scope{user: user, company: company}) do
    Repo.one(
      from u in User,
        join: c in Company,
        on: c.id == u.company_id,
        where: u.id == ^user.id and c.id == ^company.id,
        select: %{accepting?: u.accepting_chats, limit: c.chat_limit}
    )
  end

  ## By the router

  @doc """
  Gives waiting chats to people who are online, until either runs out.

  Returns `:gone` if the company no longer exists.
  """
  def share_out(company_id, online_ids) do
    if Repo.exists?(from c in Company, where: c.id == ^company_id) do
      release_departed(company_id)
      share_next(company_id, Enum.to_list(online_ids))
    else
      :gone
    end
  end

  defp share_next(company_id, online) do
    with %Chat{} = chat <- next_chat(company_id),
         agent_id when agent_id != nil <- next_agent(company_id, online) do
      # A refusal means someone acted in between. The next look sees that.
      assign(chat, agent_id)
      share_next(company_id, online)
    else
      nil -> :ok
    end
  end

  @doc "Gives one waiting chat to one person, if both are still free."
  def assign(%Chat{} = seen, agent_id) do
    move(seen.company_id, seen, fn chat ->
      with :ok <- check(chat.status == :queued, :changed),
           {:ok, user} <- lock_user(chat.company_id, agent_id),
           :ok <- check(user.accepting_chats, :away),
           :ok <- check_room(user) do
        give(chat, user, :assigned, nil)
      end
    end)
  end

  defp next_chat(company_id) do
    Repo.one(
      from c in Chat,
        where: c.company_id == ^company_id and c.status == :queued,
        order_by: [c.queued_at, c.id],
        limit: 1
    )
  end

  # Fewest chats first, then whoever has gone longest without a new one.
  defp next_agent(company_id, online) do
    Repo.one(
      from u in User,
        join: c in Company,
        on: c.id == u.company_id,
        left_join: chat in Chat,
        on: chat.agent_id == u.id and chat.status == :assigned,
        where: u.company_id == ^company_id and u.id in ^online,
        where: u.accepting_chats and is_nil(u.deactivated_at),
        group_by: [u.id, c.chat_limit],
        having: count(chat.id) < c.chat_limit,
        order_by: [count(chat.id), asc_nulls_first: u.last_assigned_at, asc: u.id],
        limit: 1,
        select: u.id
    )
  end

  ## Leaving

  @doc """
  Returns the chats of people whose account is turned off to the queue.

  They keep their first place, so nobody waits again from the back. This runs
  after the account is saved as turned off, when no new chat can reach it.
  """
  def release_departed(company_id) do
    chats =
      Repo.all(
        from c in Chat,
          join: u in User,
          on: u.id == c.agent_id,
          where: c.company_id == ^company_id and not is_nil(u.deactivated_at)
      )

    for chat <- chats do
      move(company_id, chat, &update(&1, :released, nil, status: :queued, agent_id: nil))
    end

    :ok
  end

  ## Shared steps

  # Locks the chat, checks that it is still as the caller saw it, and tells
  # everyone after the change is saved.
  defp move(company_id, %Chat{id: id, version: version}, fun) do
    result =
      Repo.transact(fn ->
        with {:ok, chat} <- Chats.lock_chat(id: id, company_id: company_id),
             :ok <- check(chat.version == version, :changed) do
          fun.(chat)
        end
      end)

    with {:ok, chat} <- result, do: {:ok, Chats.announce_move(chat)}
  end

  defp give(chat, user, kind, by_id) do
    now = DateTime.utc_now()
    Repo.update_all(from(u in User, where: u.id == ^user.id), set: [last_assigned_at: now])

    update(chat, kind, by_id,
      status: :assigned,
      agent_id: user.id,
      queued_at: chat.queued_at || now
    )
  end

  defp update(chat, kind, by_id, changes) do
    chat
    |> Ecto.Changeset.change([version: chat.version + 1] ++ changes)
    |> Repo.update()
    |> record(kind, by_id)
  end

  @doc "Adds a saved move to the history. Call it in the same transaction."
  def record(result, kind, by_id \\ nil)

  def record({:ok, chat}, kind, by_id) do
    Repo.insert!(%Event{
      company_id: chat.company_id,
      chat_id: chat.id,
      version: chat.version,
      kind: kind,
      agent_id: chat.agent_id,
      by_id: by_id
    })

    {:ok, chat}
  end

  def record(error, _kind, _by_id), do: error

  defp lock_user(company_id, id) do
    query =
      from u in User,
        where: u.id == ^id and u.company_id == ^company_id and is_nil(u.deactivated_at),
        lock: "FOR NO KEY UPDATE"

    case Repo.one(query) do
      nil -> {:error, :not_allowed}
      user -> {:ok, user}
    end
  end

  # Call this only while the person is locked.
  defp check_room(user) do
    limit = Repo.one!(from c in Company, where: c.id == ^user.company_id, select: c.chat_limit)
    held = from c in Chat, where: c.agent_id == ^user.id and c.status == :assigned
    check(Repo.aggregate(held, :count) < limit, :full)
  end

  defp check(true, _reason), do: :ok
  defp check(false, reason), do: {:error, reason}
end
