defmodule Wicketdesk.Chats do
  @moduledoc """
  Conversations between customers and staff.

  The rules that keep messages safe:

    * A message is saved first and shown to others afterwards.
    * Numbers are given out while the chat's row is locked, so they have no
      gaps or repeats and every screen shows the same order.
    * Sending the same message again returns the first copy.
    * Live updates may be missed. A screen that sees a gap, or reconnects,
      asks for everything after the last number it has.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Scope, User}
  alias Wicketdesk.Assignments
  alias Wicketdesk.Chats.{Chat, Customer, Message}
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.{Repo, Token}

  @page 200
  @inbox_limit 100
  @preview_length 120
  @max_id 9_223_372_036_854_775_807

  def page_size, do: @page
  def inbox_limit, do: @inbox_limit

  ## Who is asking

  def get_company_by_chat_key(key) do
    case Ecto.UUID.cast(key) do
      {:ok, key} -> Repo.get_by(Company, chat_key: key)
      :error -> nil
    end
  end

  @doc "Identifies a customer by the company's chat key and their private token."
  def identify_customer(key, token) when is_binary(key) and is_binary(token) do
    with true <- Token.valid?(token),
         %Company{id: id} <- get_company_by_chat_key(key) do
      hash = Token.fingerprint(token)
      {:ok, %Customer{company_id: id, token_hash: hash}}
    else
      _ -> :error
    end
  end

  def identify_customer(_key, _token), do: :error

  ## Live updates

  @doc """
  Follows one chat. Subscribe before reading messages, so that nothing can
  arrive unseen between the two.

  Sends `{:message, message}`, `{:typing, who}` and `{:holder, holder}`, which
  says who has the chat now. A customer can follow their chat before it exists.
  """
  def subscribe(chat_or_customer) do
    Phoenix.PubSub.subscribe(Wicketdesk.PubSub, chat_topic(chat_or_customer))
  end

  def unsubscribe(chat_or_customer) do
    Phoenix.PubSub.unsubscribe(Wicketdesk.PubSub, chat_topic(chat_or_customer))
  end

  @doc "Follows a company's list of chats. Sends `{:chat, chat}`."
  def subscribe_inbox(%Scope{company: company}) do
    Phoenix.PubSub.subscribe(Wicketdesk.PubSub, inbox_topic(company.id))
  end

  @doc "Says that someone is typing. This is never saved."
  def typing(chat_or_customer, who) do
    broadcast(chat_topic(chat_or_customer), {:typing, who})
  end

  defp chat_topic(%{company_id: company_id, token_hash: hash}),
    do: "chat:#{company_id}:#{Base.url_encode64(hash)}"

  defp inbox_topic(company_id), do: "inbox:#{company_id}"

  defp broadcast(topic, event),
    do: Phoenix.PubSub.broadcast(Wicketdesk.PubSub, topic, event)

  ## Reading, for staff

  @doc """
  The queue first, then the caller's chats, then everyone else's, then closed
  ones. The list is cut at the end, so the first two are the last to be lost.
  In each part, the longest wait for an answer is at the top.
  """
  def list_chats(%Scope{company: company, user: user}) do
    Repo.all(
      from c in Chat,
        join: m in Message,
        on: m.chat_id == c.id and m.seq == c.last_seq,
        where: c.company_id == ^company.id,
        order_by: [
          desc: c.status == :queued,
          desc: coalesce(c.agent_id == ^user.id, false),
          desc: c.status == :assigned,
          asc_nulls_last: c.waiting_since,
          desc: c.last_message_at,
          desc: c.id
        ],
        limit: @inbox_limit,
        preload: :agent,
        select_merge: %{preview: fragment("left(?, ?)", m.body, @preview_length)}
    )
  end

  @doc "Sorts one part of the list the same way as `list_chats/1`."
  def sort_chats(chats) do
    {waiting, answered} = Enum.split_with(chats, & &1.waiting_since)

    Enum.sort_by(waiting, & &1.waiting_since, DateTime) ++
      Enum.sort_by(answered, & &1.last_message_at, {:desc, DateTime})
  end

  def get_chat(%Scope{company: company}, id) do
    with {:ok, id} when id in 1..@max_id <- Ecto.Type.cast(:id, id),
         %Chat{} = chat <- Repo.get_by(Chat, id: id, company_id: company.id) do
      {:ok, Repo.preload(chat, :agent)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "The newest messages, oldest first. `:before` gives the ones before a number."
  def recent_messages(%Scope{company: company}, %Chat{id: id}, opts \\ []) do
    query =
      from m in Message,
        where: m.chat_id == ^id and m.company_id == ^company.id,
        order_by: [desc: m.seq],
        limit: @page,
        preload: :user

    query =
      if before = opts[:before], do: where(query, [m], m.seq < ^before), else: query

    query |> Repo.all() |> Enum.reverse()
  end

  @doc "Whether this person's reply with this ID was saved."
  def sent?(%Scope{company: company, user: user}, %Chat{id: id}, client_id) do
    case Ecto.UUID.cast(client_id) do
      {:ok, client_id} ->
        Repo.exists?(
          from m in Message,
            where: m.chat_id == ^id and m.company_id == ^company.id,
            where: m.client_id == ^client_id and m.user_id == ^user.id
        )

      :error ->
        false
    end
  end

  @doc "Every message after a number."
  def messages_after(%Scope{company: company}, %Chat{id: id}, seq) do
    Repo.all(
      from m in Message,
        where: m.chat_id == ^id and m.company_id == ^company.id and m.seq > ^seq,
        order_by: m.seq,
        preload: :user
    )
  end

  ## Reading, for a customer

  @doc "Up to one page of the customer's own messages after a number."
  def customer_messages(%Customer{} = customer, seq) do
    Repo.all(
      from m in Message,
        join: c in Chat,
        on: c.id == m.chat_id,
        where: c.company_id == ^customer.company_id and c.token_hash == ^customer.token_hash,
        where: m.seq > ^seq,
        order_by: m.seq,
        limit: @page,
        preload: :user
    )
  end

  @doc "Whether this customer has written before."
  def started?(%Customer{company_id: company_id, token_hash: hash}) do
    Repo.exists?(from c in Chat, where: c.company_id == ^company_id and c.token_hash == ^hash)
  end

  @doc "Who has the customer's chat, or nil before their first message."
  def customer_holder(%Customer{company_id: company_id, token_hash: hash}) do
    chat = Repo.get_by(Chat, company_id: company_id, token_hash: hash)
    if chat, do: chat |> Repo.preload(:agent) |> holder()
  end

  defp holder(chat), do: Map.take(chat, [:version, :status, :agent])

  ## Sending

  @doc """
  Saves a customer's message. Their first message creates the chat, so staff
  never see an empty one.
  """
  def send_from_customer(%Customer{} = customer, attrs) do
    message = %Message{company_id: customer.company_id, sender: :customer}

    save(message, attrs, fn -> find_or_create_chat(customer, attrs) end)
  end

  @doc """
  Saves a reply from the person who has the chat.

  `seen` is the chat as their screen shows it. If it has moved since, the
  answer is `{:error, :moved}` and nothing is sent.
  """
  def send_from_staff(%Scope{company: company, user: user}, %Chat{} = seen, attrs) do
    message = %Message{company_id: company.id, sender: :staff, user_id: user.id}

    find_chat = fn ->
      with {:ok, chat} <- lock_chat(id: seen.id, company_id: company.id),
           :ok <- check_active(user) do
        {:ok, chat}
      end
    end

    still_theirs = fn chat ->
      if chat.agent_id == user.id and chat.version == seen.version,
        do: :ok,
        else: {:error, :moved}
    end

    save(message, attrs, find_chat, still_theirs)
  end

  defp save(message, attrs, find_chat, allowed \\ fn _chat -> :ok end) do
    changeset = Message.changeset(message, attrs)

    result =
      Repo.transact(fn ->
        with {:ok, _} <- Ecto.Changeset.apply_action(changeset, :insert),
             {:ok, chat} <- find_chat.() do
          # A repeat of a saved message gets its answer even if the chat has
          # moved since.
          case find_earlier_copy(chat, changeset) do
            nil -> with :ok <- allowed.(chat), do: add(chat, changeset)
            earlier -> {:ok, {chat, earlier}}
          end
        end
      end)

    # A repeat is announced too. The first try may have been saved just before
    # its connection died, and screens ignore numbers they already have.
    with {:ok, {chat, message}} <- result do
      message = Repo.preload(message, :user)
      broadcast(chat_topic(chat), {:message, message})
      if chat.last_seq == message.seq, do: announce_chat(chat, message)
      {:ok, message}
    end
  end

  defp announce_chat(chat, message) do
    preview = String.slice(message.body, 0, @preview_length)
    announce_move(%{chat | preview: preview})

    if chat.status == :queued, do: Assignments.Router.notify(chat.company_id)
  end

  @doc """
  Tells staff and the customer how a chat stands now, and returns it.

  `preview` is nil if only the holder changed.
  """
  def announce_move(chat) do
    chat = Repo.preload(chat, :agent, force: true)
    broadcast(inbox_topic(chat.company_id), {:chat, chat})
    broadcast(chat_topic(chat), {:holder, holder(chat)})
    chat
  end

  defp find_earlier_copy(chat, changeset) do
    message = Ecto.Changeset.apply_changes(changeset)

    Repo.one(
      from m in Message,
        where: m.chat_id == ^chat.id and m.client_id == ^message.client_id,
        where: m.sender == ^message.sender,
        where: fragment("? IS NOT DISTINCT FROM ?", m.user_id, type(^message.user_id, :id))
    )
  end

  # The chat's row is locked here, so nobody else can take the same number.
  # `log: false` keeps the text of messages out of the logs.
  defp add(chat, changeset) do
    seq = chat.last_seq + 1

    with {:ok, message} <-
           changeset
           |> Ecto.Changeset.change(chat_id: chat.id, seq: seq)
           |> Repo.insert(log: false),
         {:ok, chat} <-
           chat
           |> Ecto.Changeset.change(
             last_seq: seq,
             last_message_at: message.inserted_at,
             waiting_since: waiting_since(chat, message)
           )
           |> join_queue(chat, message) do
      {:ok, {chat, message}}
    end
  end

  # A first message, or one in a closed chat, puts the customer in the queue.
  defp join_queue(changeset, %{version: version, status: status}, %{sender: :customer} = message)
       when version == 0 or status == :closed do
    changeset
    |> Ecto.Changeset.change(
      status: :queued,
      queued_at: message.inserted_at,
      version: version + 1
    )
    |> Repo.update()
    |> Assignments.record(:queued)
  end

  defp join_queue(changeset, _chat, _message), do: Repo.update(changeset)

  defp waiting_since(_chat, %{sender: :staff}), do: nil
  defp waiting_since(chat, message), do: chat.waiting_since || message.inserted_at

  defp find_or_create_chat(%Customer{} = customer, attrs) do
    key = [company_id: customer.company_id, token_hash: customer.token_hash]

    with {:error, :not_found} <- lock_chat(key),
         new = Chat.changeset(struct!(Chat, [queued_at: DateTime.utc_now()] ++ key), attrs),
         # Two tabs may start the same chat at once. The second one waits here,
         # adds nothing, and then finds the first one's chat.
         {:ok, _} <-
           Repo.insert(new,
             on_conflict: :nothing,
             conflict_target: [:company_id, :token_hash]
           ) do
      lock_chat(key)
    end
  end

  @doc "Locks a chat until the transaction ends."
  def lock_chat(key) do
    case Repo.one(from c in Chat, where: ^key, lock: "FOR NO KEY UPDATE") do
      nil -> {:error, :not_found}
      chat -> {:ok, chat}
    end
  end

  # The page may have been open since before the account was turned off.
  defp check_active(user) do
    active? = Repo.exists?(from u in User, where: u.id == ^user.id and is_nil(u.deactivated_at))
    if active?, do: :ok, else: {:error, :not_allowed}
  end
end
