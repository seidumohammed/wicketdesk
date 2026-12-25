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

  When someone with chats goes offline, a deadline is saved for them. If they
  are back in time it is removed and nothing moves. If not, their chats return
  to the queue in their old places. The deadline is in the database, so a
  crash or a restart does not lose it.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Scope, User}
  alias Wicketdesk.Assignments.Router
  alias Wicketdesk.{Activity, Chats, Companies, OpeningHours, Presence, Repo}
  alias Wicketdesk.Chats.{Chat, Event}
  alias Wicketdesk.Companies.Company

  ## By hand

  @doc """
  Takes a chat from the queue, from a colleague, or back from the closed ones.

  Returns `{:error, :changed}` if it moved since the caller saw it, and
  `{:error, :full}` if the caller has no room.
  """
  def take(%Scope{user: user, company: company}, %Chat{} = seen) do
    company.id
    |> move(seen, fn chat ->
      with :ok <- check(chat.agent_id != user.id, :changed),
           {:ok, user} <- lock_user(company.id, user.id),
           :ok <- check_room(user) do
        give(chat, user, :taken, user.id)
      end
    end)
    |> then_look(company.id)
  end

  @doc """
  Passes the caller's chat to a colleague, with a private note if there is one.

  The colleague must be online, take new chats and have room. The note and the
  move are saved together, or neither is.
  """
  def pass(%Scope{user: user, company: company} = scope, %Chat{} = seen, to_id, note \\ nil) do
    result =
      Repo.transact(fn ->
        with {:ok, chat} <- lock_as_seen(company.id, seen),
             :ok <- check(chat.agent_id == user.id, :changed),
             :ok <- check(to_id != user.id, :not_allowed),
             {:ok, to} <- lock_user(company.id, to_id),
             :ok <- check(to.accepting_chats and online?(to), :away),
             :ok <- check_room(to),
             {:ok, note} <- insert_note(scope, chat, note),
             {:ok, chat} <- give(chat, to, :passed, user.id) do
          {:ok, {chat, note}}
        end
      end)

    with {:ok, {chat, note}} <- result do
      if note, do: Chats.announce_note(note)
      then_look({:ok, Chats.announce_move(chat)}, company.id)
    end
  end

  defp insert_note(_scope, _chat, nil), do: {:ok, nil}
  defp insert_note(scope, chat, attrs), do: Chats.insert_note(scope, chat, attrs)

  defp online?(user), do: MapSet.member?(Presence.online_ids(user.company_id), user.id)

  @doc "Colleagues who can be given a chat now, as `%{id, name, held, limit}`."
  def free_colleagues(%Scope{user: user, company: company}) do
    online = company.id |> Presence.online_ids() |> MapSet.delete(user.id) |> Enum.to_list()

    Repo.all(
      from [u, c, chat] in free_agents(company.id, online),
        order_by: [count(chat.id), u.name, u.id],
        select: %{id: u.id, name: u.name, held: count(chat.id), limit: c.chat_limit}
    )
  end

  # Whoever had the chat now has room for the next one.
  defp then_look(result, company_id) do
    with {:ok, _} <- result, do: Router.notify(company_id)
    result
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
    company.id
    |> move(seen, fn chat ->
      with :ok <- check(chat.agent_id == user.id, :changed) do
        update(chat, :closed, user.id,
          status: :closed,
          agent_id: nil,
          queued_at: nil,
          waiting_since: nil
        )
      end
    end)
    |> then_look(company.id)
  end

  @doc "Says whether the caller wants new chats. The ones they have stay."
  def set_accepting(%Scope{user: user, company: company}, accepting?)
      when is_boolean(accepting?) do
    {:ok, _} =
      Repo.transact(fn ->
        {changed, _} =
          Repo.update_all(
            from(u in User,
              where: u.id == ^user.id and u.company_id == ^company.id,
              where: u.accepting_chats != ^accepting?
            ),
            set: [accepting_chats: accepting?]
          )

        kind = if accepting?, do: :started_chats, else: :stopped_chats
        if changed == 1, do: Activity.record!(user, kind)
        {:ok, changed}
      end)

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

  @doc "How long someone may be offline before their chats move, in milliseconds."
  def grace, do: Application.fetch_env!(:wicketdesk, :handover_ms)

  @doc """
  Moves on the chats of people who left, then gives waiting chats to people
  who are online, until either runs out.

  No chat moves because of a deadline before `not_before`. While the company
  is closed, waiting chats stay in the queue, where people can take them.

  Returns `{:ok, time}` with the next moment to look again, or `{:ok, nil}` if
  there is none, or `:gone` if the company no longer exists.
  """
  def share_out(company_id, online_ids, not_before \\ nil) do
    online = Enum.to_list(online_ids)

    if company = Repo.get(Company, company_id) do
      release_departed(company_id)
      update_deadlines(company_id, online, not_before)

      # Someone who has no chats left needs no deadline any more.
      if hand_over(company_id, online) != [],
        do: update_deadlines(company_id, online, not_before)

      opening = OpeningHours.next_opening(company)
      if is_nil(opening), do: share_next(company_id, online)

      # With nobody online there is no need to wake up for the opening. The
      # first person to come is noticed anyway.
      times = [next_deadline(company_id, online), if(online != [], do: opening)]
      {:ok, times |> Enum.reject(&is_nil/1) |> Enum.min(DateTime, fn -> nil end)}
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
      from [u, c, chat] in free_agents(company_id, online),
        order_by: [count(chat.id), asc_nulls_first: u.last_assigned_at, asc: u.id],
        limit: 1,
        select: u.id
    )
  end

  defp free_agents(company_id, online) do
    from u in User,
      join: c in Company,
      on: c.id == u.company_id,
      left_join: chat in Chat,
      on: chat.agent_id == u.id and chat.status == :assigned,
      where: u.company_id == ^company_id and u.id in ^online,
      where: u.accepting_chats and is_nil(u.deactivated_at),
      group_by: [u.id, c.chat_limit],
      having: count(chat.id) < c.chat_limit
  end

  ## Going offline

  @doc "When the chats of each offline person move on, as `%{user_id => time}`."
  def away_deadlines(%Scope{company: company}) do
    Map.new(
      Repo.all(
        from u in User,
          where: u.company_id == ^company.id and not is_nil(u.away_deadline),
          select: {u.id, u.away_deadline}
      )
    )
  end

  # Looks at who is offline now, not at who just left. A departure that nobody
  # noticed, such as one during a crash, is therefore found the next time.
  defp update_deadlines(company_id, online, not_before) do
    people = from u in User, as: :user, where: u.company_id == ^company_id
    held = from c in Chat, where: c.agent_id == parent_as(:user).id and c.status == :assigned
    deadline = DateTime.add(DateTime.utc_now(), grace(), :millisecond)

    back = where(people, [u], not is_nil(u.away_deadline))
    back = where(back, [u], u.id in ^online or not exists(held))
    gone = where(people, [u], is_nil(u.away_deadline) and u.id not in ^online and exists(held))

    changed = set_deadline(back, nil) + set_deadline(gone, deadline)

    # Saved before the server started, when it could not see who came back.
    restarted =
      if not_before,
        do: set_deadline(where(people, [u], u.away_deadline < ^not_before), not_before),
        else: 0

    if changed + restarted > 0, do: Companies.announce(company_id)
  end

  # One person at a time. Locking several at once, in no fixed order, could
  # leave two routers waiting for each other.
  defp set_deadline(people, deadline) do
    Enum.sum_by(Repo.all(select(people, [u], u.id)), fn id ->
      {count, _} =
        Repo.update_all(where(people, [u], u.id == ^id), set: [away_deadline: deadline])

      count
    end)
  end

  defp hand_over(company_id, online) do
    chats =
      Repo.all(
        from c in Chat,
          join: u in User,
          on: u.id == c.agent_id,
          where: c.company_id == ^company_id and c.status == :assigned,
          where: u.id not in ^online and u.away_deadline <= ^DateTime.utc_now(),
          order_by: [c.queued_at, c.id]
      )

    for chat <- chats, do: release_absent(chat)
  end

  @doc """
  Returns one chat to the queue if its holder's deadline has passed.

  A second router with the same idea finds a new version and changes nothing.
  """
  def release_absent(%Chat{} = seen) do
    move(seen.company_id, seen, fn chat ->
      with :ok <- check(chat.status == :assigned, :changed),
           {:ok, user} <- lock_user(chat.company_id, chat.agent_id),
           # They may have come back while this was waiting for the lock.
           :ok <- check(past?(user.away_deadline), :back) do
        update(chat, :handed_over, nil, status: :queued, agent_id: nil)
      end
    end)
  end

  defp past?(nil), do: false
  defp past?(deadline), do: DateTime.compare(deadline, DateTime.utc_now()) != :gt

  defp next_deadline(company_id, online) do
    Repo.one(
      from u in User,
        where: u.company_id == ^company_id and u.id not in ^online,
        select: min(u.away_deadline)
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
  defp move(company_id, seen, fun) do
    result =
      Repo.transact(fn ->
        with {:ok, chat} <- lock_as_seen(company_id, seen), do: fun.(chat)
      end)

    with {:ok, chat} <- result, do: {:ok, Chats.announce_move(chat)}
  end

  defp lock_as_seen(company_id, %Chat{id: id, version: version}) do
    with {:ok, chat} <- Chats.lock_chat(id: id, company_id: company_id),
         :ok <- check(chat.version == version, :changed),
         do: {:ok, chat}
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
      seq: chat.last_seq,
      while_closed: kind == :queued and closed?(chat.company_id),
      kind: kind,
      agent_id: chat.agent_id,
      by_id: by_id
    })

    {:ok, chat}
  end

  def record(error, _kind, _by_id), do: error

  defp closed?(company_id), do: not OpeningHours.open?(Repo.get!(Company, company_id))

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
