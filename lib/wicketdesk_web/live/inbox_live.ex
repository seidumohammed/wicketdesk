defmodule WicketdeskWeb.InboxLive do
  @moduledoc """
  The shared inbox: the queue, a list of chats, and one of them open.

  Only the person who has a chat can reply. Everyone else can read it and
  take it.

  A reply gets its ID before it is sent. If the connection drops and the
  browser offers the same text again, the ID shows whether it was saved.
  """
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.Links, only: [linked: 1]

  alias Wicketdesk.Accounts.{Roles, User}
  alias Wicketdesk.{Assignments, Chats, Companies, Presence}
  alias Wicketdesk.Chats.{Chat, Message}

  @typing_every 2_000
  @typing_shown 4_000
  @most_closed 50

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if connected?(socket) do
      Chats.subscribe_inbox(scope)
      Companies.subscribe(scope)
      Presence.subscribe(scope.company.id)
    end

    {:ok,
     socket
     |> assign(chat: nil, drafts: %{}, typing: nil, typing_timer: nil, typed_at: nil)
     |> assign(first_seq: 1, last_seq: 0, news: nil, now: DateTime.utc_now())
     |> assign(settings: Assignments.settings(scope))
     |> assign(online: Presence.online_ids(scope.company.id))
     |> assign(away: Assignments.away_deadlines(scope))
     |> stream_configure(:messages, dom_id: &"message-#{&1.id}")
     |> stream(:messages, [])
     |> assign_chats(Chats.list_chats(scope))}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    case Chats.get_chat(socket.assigns.current_scope, id) do
      {:ok, chat} ->
        {:noreply, socket |> leave_chat() |> open_chat(chat)}

      {:error, :not_found} ->
        {:noreply,
         socket |> put_flash(:error, "That chat was not found.") |> push_patch(to: ~p"/inbox")}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, leave_chat(socket)}

  defp leave_chat(%{assigns: %{chat: nil}} = socket), do: socket

  defp leave_chat(%{assigns: %{chat: chat}} = socket) do
    if connected?(socket), do: Chats.unsubscribe(chat)
    socket |> show_typing(nil) |> assign(chat: nil, typed_at: nil)
  end

  defp open_chat(socket, chat) do
    # Subscribe first, then read. The other way round could miss a message.
    if connected?(socket), do: Chats.subscribe(chat)
    messages = Chats.recent_messages(socket.assigns.current_scope, chat)

    socket
    |> assign(chat: chat, first_seq: hd(messages).seq, last_seq: List.last(messages).seq)
    |> assign(drafts: Map.put_new_lazy(socket.assigns.drafts, chat.id, &new_draft/0))
    |> stream(:messages, messages, reset: true)
  end

  ## Live updates

  @impl true
  def handle_info({:chat, chat}, socket) do
    known = Enum.find(socket.assigns.chats, &(&1.id == chat.id))

    # Every change raises one of these, so a lower one is old news.
    if known && (known.last_seq > chat.last_seq or known.version > chat.version) do
      {:noreply, socket}
    else
      chat = %{chat | preview: chat.preview || (known && known.preview)}
      others = Enum.reject(socket.assigns.chats, &(&1.id == chat.id))

      {:noreply,
       socket
       |> tell_about_new_chat(known, chat)
       |> refresh_open_chat(chat)
       |> assign_chats([chat | others])}
    end
  end

  # For the customer's screen. This page gets the same news as a `:chat`.
  def handle_info({:holder, _holder}, socket), do: {:noreply, socket}

  def handle_info(:company_changed, socket) do
    scope = socket.assigns.current_scope

    {:noreply,
     assign(socket,
       settings: Assignments.settings(scope),
       away: Assignments.away_deadlines(scope)
     )}
  end

  def handle_info(%{event: "presence_diff"}, socket) do
    company_id = socket.assigns.current_scope.company.id
    {:noreply, assign(socket, online: Presence.online_ids(company_id))}
  end

  def handle_info({:message, message}, socket), do: {:noreply, receive_message(socket, message)}

  def handle_info({:typing, _who}, %{assigns: %{chat: nil}} = socket), do: {:noreply, socket}

  def handle_info({:typing, :customer}, socket) do
    {:noreply, show_typing(socket, "#{Chat.label(socket.assigns.chat)} is typing")}
  end

  def handle_info({:typing, {:staff, user}}, socket) do
    if user.id == socket.assigns.current_scope.user.id,
      do: {:noreply, socket},
      else: {:noreply, show_typing(socket, "#{user.name} is also writing a reply")}
  end

  def handle_info(:typing_ended, socket), do: {:noreply, show_typing(socket, nil)}

  defp tell_about_new_chat(socket, known, chat) do
    me = socket.assigns.current_scope.user.id
    mine? = &match?(%{agent_id: ^me}, &1)

    cond do
      mine?.(chat) and not mine?.(known) -> assign(socket, news: "#{Chat.label(chat)} is yours")
      mine?.(known) and not mine?.(chat) -> assign(socket, news: nil)
      true -> socket
    end
  end

  defp refresh_open_chat(%{assigns: %{chat: %{id: id}}} = socket, %{id: id} = chat),
    do: assign(socket, chat: chat)

  defp refresh_open_chat(socket, _other_chat), do: socket

  defp receive_message(%{assigns: %{chat: %{id: id}, last_seq: last}} = socket, message)
       when message.chat_id == id and message.seq > last do
    # A jump in the numbers means an update was missed, so read them all.
    new =
      if message.seq == last + 1,
        do: [message],
        else: Chats.messages_after(socket.assigns.current_scope, socket.assigns.chat, last)

    socket
    |> show_typing(nil)
    |> assign(last_seq: List.last(new).seq)
    |> stream(:messages, new)
  end

  defp receive_message(socket, _repeat_or_other_chat), do: socket

  defp show_typing(socket, text) do
    if socket.assigns.typing_timer, do: Process.cancel_timer(socket.assigns.typing_timer)
    timer = text && Process.send_after(self(), :typing_ended, @typing_shown)
    assign(socket, typing: text, typing_timer: timer)
  end

  defp assign_chats(socket, chats) do
    me = socket.assigns.current_scope.user.id
    waiting = Enum.count(chats, & &1.waiting_since)
    title = if waiting > 0, do: "Inbox (#{waiting} waiting)", else: "Inbox"
    parts = Enum.group_by(chats, &part(&1, me))
    closed = parts |> Map.get(:closed, []) |> Chats.sort_chats() |> Enum.take(@most_closed)

    assign(socket,
      chats: Enum.reject(chats, &(&1.status == :closed)) ++ closed,
      queue:
        parts
        |> Map.get(:queue, [])
        |> Enum.sort_by(&{DateTime.to_unix(&1.queued_at, :microsecond), &1.id}),
      mine: parts |> Map.get(:mine, []) |> Chats.sort_chats(),
      team: parts |> Map.get(:team, []) |> Chats.sort_chats(),
      closed: closed,
      waiting: waiting,
      page_title: title
    )
  end

  defp part(%{status: :queued}, _me), do: :queue
  defp part(%{status: :closed}, _me), do: :closed
  defp part(%{agent_id: me}, me), do: :mine
  defp part(_chat, _me), do: :team

  ## Sharing out the work

  @impl true
  def handle_event("set_accepting", _params, socket) do
    %{current_scope: scope, settings: settings} = socket.assigns
    :ok = Assignments.set_accepting(scope, not settings.accepting?)
    {:noreply, assign(socket, settings: Assignments.settings(scope))}
  end

  def handle_event("take_next", _params, socket) do
    case Assignments.take_next(socket.assigns.current_scope) do
      {:ok, chat} -> {:noreply, socket |> clear_flash() |> push_patch(to: ~p"/inbox/#{chat}")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, not_taken(reason, socket))}
    end
  end

  def handle_event(_event, _params, %{assigns: %{chat: nil}} = socket), do: {:noreply, socket}

  def handle_event("take", _params, socket) do
    {:noreply, move(socket, &Assignments.take/2, &not_taken/2)}
  end

  def handle_event("close", _params, socket) do
    {:noreply,
     move(socket, &Assignments.close/2, fn _, _ ->
       "This chat has moved, so it was not closed."
     end)}
  end

  def handle_event("draft", %{"reply" => reply}, socket) do
    {:noreply, socket |> tell_typing() |> keep_draft(reply)}
  end

  # The browser sends this after a reconnect, with whatever was in the box.
  # That may be a reply that was saved just before the connection was lost.
  def handle_event("recover_draft", %{"reply" => reply}, socket) do
    scope = socket.assigns.current_scope

    if Chats.sent?(scope, socket.assigns.chat, reply["client_id"]),
      do: {:noreply, clear_draft(socket)},
      else: {:noreply, keep_draft(socket, reply)}
  end

  def handle_event("send", %{"reply" => reply}, socket) do
    %{current_scope: scope, chat: chat} = socket.assigns

    case Chats.send_from_staff(scope, chat, reply) do
      {:ok, message} ->
        {:noreply, socket |> clear_flash() |> receive_message(message) |> clear_draft()}

      {:error, %Ecto.Changeset{errors: errors}} ->
        socket = keep_draft(socket, reply)

        case errors[:body] do
          {_, [validation: :required]} -> {:noreply, socket}
          _ -> {:noreply, put_flash(socket, :error, not_sent())}
        end

      {:error, :moved} ->
        text = "This chat has moved, so your reply was not sent. Your text is still here."
        {:noreply, socket |> keep_draft(reply) |> read_chat_again() |> put_flash(:error, text)}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Your reply was not sent.")}
    end
  end

  def handle_event("show_earlier", _params, socket) do
    %{current_scope: scope, chat: chat, first_seq: first} = socket.assigns

    case Chats.recent_messages(scope, chat, before: first) do
      [] ->
        {:noreply, socket}

      earlier ->
        # Each one goes in at the top, so the newest of them goes first.
        {:noreply,
         socket
         |> assign(first_seq: hd(earlier).seq)
         |> stream(:messages, Enum.reverse(earlier), at: 0)}
    end
  end

  defp move(socket, action, explain) do
    case action.(socket.assigns.current_scope, socket.assigns.chat) do
      {:ok, chat} ->
        socket |> clear_flash() |> assign(chat: chat)

      {:error, reason} ->
        socket |> read_chat_again() |> put_flash(:error, explain.(reason, socket))
    end
  end

  # The screen was out of date, so show who has the chat now.
  defp read_chat_again(socket) do
    case Chats.get_chat(socket.assigns.current_scope, socket.assigns.chat.id) do
      {:ok, chat} -> assign(socket, chat: chat)
      {:error, :not_found} -> socket
    end
  end

  defp not_taken(:full, socket) do
    chats =
      if socket.assigns.settings.limit == 1,
        do: "1 chat",
        else: "#{socket.assigns.settings.limit} chats"

    "You already have #{chats}. Close one before you take another."
  end

  defp not_taken(:changed, _socket),
    do: "Someone was faster. The page now shows who has this chat."

  defp not_taken(:nobody_waiting, _socket), do: "Nobody is waiting any more."
  defp not_taken(_reason, _socket), do: "You cannot take this chat."

  defp not_sent do
    "Your reply was not sent. It can have at most #{Message.max_length()} characters."
  end

  defp new_draft, do: %{"client_id" => Ecto.UUID.generate(), "body" => ""}

  defp keep_draft(socket, %{"client_id" => id, "body" => body}) do
    id = if match?({:ok, _}, Ecto.UUID.cast(id)), do: id, else: Ecto.UUID.generate()
    put_draft(socket, %{"client_id" => id, "body" => body})
  end

  # LiveView never changes a box the person is typing in, so the page is told
  # to empty it.
  defp clear_draft(socket), do: socket |> put_draft(new_draft()) |> push_event("reply_sent", %{})

  defp put_draft(socket, draft) do
    assign(socket, drafts: Map.put(socket.assigns.drafts, socket.assigns.chat.id, draft))
  end

  defp tell_typing(socket) do
    now = System.monotonic_time(:millisecond)
    last = socket.assigns.typed_at

    if last && now - last < @typing_every do
      socket
    else
      Chats.typing(socket.assigns.chat, {:staff, socket.assigns.current_scope.user})
      assign(socket, typed_at: now)
    end
  end

  ## Page

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:inbox} full>
      <div
        id="inbox"
        class={["inbox", @chat && "inbox-open"]}
        phx-hook="WaitingTimes"
        data-now={DateTime.to_iso8601(@now)}
      >
        <section id="rail" class="rail" aria-labelledby="queue-title">
          <h2 id="queue-title">Queue</h2>
          <p :if={@queue == []} class="quiet">Nobody is waiting for someone to answer.</p>
          <ol
            :if={@queue != []}
            id="queue"
            tabindex="0"
            aria-label="Customers in the queue"
          >
            <li :for={chat <- @queue} id={"queued-#{chat.id}"}>
              <.link patch={~p"/inbox/#{chat}"} aria-current={@chat && @chat.id == chat.id && "true"}>
                <strong>{Chat.label(chat)}</strong>
                <span data-since={DateTime.to_iso8601(chat.queued_at)}>
                  {clock(chat.queued_at, @current_scope.company)}
                </span>
              </.link>
            </li>
          </ol>
          <.button :if={@queue != []} phx-click="take_next">Take the next one</.button>
        </section>

        <section class="chat-list" aria-labelledby="chats-title">
          <h1 id="chats-title">Inbox</h1>
          <p class="quiet">{waiting_text(@waiting)}</p>
          <div class="accepting">
            <button
              id="accepting"
              type="button"
              class="switch"
              role="switch"
              aria-checked={to_string(@settings.accepting?)}
              phx-click="set_accepting"
            >
              Give me new chats
            </button>
          </div>
          <p class="news" role="status">{@news}</p>

          <h2 id="mine-title">Your chats {length(@mine)}/{@settings.limit}</h2>
          <p :if={@mine == []} class="quiet">You have no chats.</p>
          <.chat_links title="mine-title" chats={@mine} open={@chat} scope={@current_scope} />

          <%= if @team != [] do %>
            <h2 id="team-title">With colleagues</h2>
            <.chat_links title="team-title" chats={@team} open={@chat} scope={@current_scope}>
              <:note :let={chat}>
                {holder_text(chat, @online)}
                <.moves_on chat={chat} online={@online} away={@away} />
              </:note>
            </.chat_links>
          <% end %>

          <%= if @closed != [] do %>
            <h2 id="closed-title">Closed</h2>
            <.chat_links title="closed-title" chats={@closed} open={@chat} scope={@current_scope} />
          <% end %>
          <p :if={length(@chats) >= Chats.inbox_limit()} class="quiet p-4">
            Only the first {Chats.inbox_limit()} chats are shown.
          </p>
          <p class="chat-link">
            Customers write to you on <a
              href={~p"/chat/#{@current_scope.company.chat_key}"}
              target="_blank"
            >your chat page</a>.
          </p>
        </section>

        <section :if={@chat} class="conversation" aria-labelledby="chat-title">
          <header>
            <.link patch={~p"/inbox"} class="button back">Back</.link>
            <div class="conversation-title">
              <h2 id="chat-title" tabindex="-1" phx-mounted={JS.focus()}>{Chat.label(@chat)}</h2>
              <p id="chat-holder" class="quiet" role="status">
                {if mine?(@chat, @current_scope),
                  do: "You have this chat",
                  else: holder_text(@chat, @online)}
              </p>
              <.moves_on chat={@chat} online={@online} away={@away} />
            </div>
            <.button :if={mine?(@chat, @current_scope)} phx-click="close">Close chat</.button>
            <.button
              :if={not mine?(@chat, @current_scope)}
              variant="primary"
              phx-click="take"
              data-confirm={
                @chat.agent && MapSet.member?(@online, @chat.agent_id) &&
                  "#{User.first_name(@chat.agent)} is online. Take this chat from them?"
              }
            >
              {if @chat.status == :closed, do: "Open again", else: "Take this chat"}
            </.button>
          </header>
          <div
            id={"scroll-#{@chat.id}"}
            class="chat-scroll"
            phx-hook="StayAtEnd"
            tabindex="0"
            aria-label="Messages"
          >
            <.button :if={@first_seq > 1} type="button" phx-click="show_earlier">
              Show earlier messages
            </.button>
            <ol id={"messages-#{@chat.id}"} class="messages" role="log" phx-update="stream">
              <li
                :for={{id, message} <- @streams.messages}
                id={id}
                class={[
                  "message",
                  "from-#{message.sender}",
                  message.sender == :staff && "message-own"
                ]}
              >
                <p class="message-who">{sender(message, @chat, @current_scope)}</p>
                <p class="bubble">{linked(message.body)}</p>
                <p class="message-note">{clock(message.inserted_at, @current_scope.company)}</p>
              </li>
            </ol>
          </div>
          <p class="typing" aria-live="polite">{@typing}</p>
          <.reply_form
            chat={@chat}
            draft={@drafts[@chat.id]}
            staff={@current_scope.user}
            mine?={mine?(@chat, @current_scope)}
          />
          <p :if={not mine?(@chat, @current_scope)} class="not-yours quiet">
            {if @chat.status == :closed,
              do: "Open this chat again to reply.",
              else: "Take this chat to reply."}
          </p>
        </section>

        <section :if={is_nil(@chat)} class="conversation conversation-empty">
          <p :if={@chats != []} class="quiet">Choose a chat to read and answer it.</p>
          <div :if={@chats == []} class="first-steps">
            <h2>No customer has written yet</h2>
            <ol>
              <li>
                Try it yourself: open
                <a
                  href={~p"/chat/#{@current_scope.company.chat_key}"}
                  target="_blank"
                >your chat page</a> and write as a customer.
              </li>
              <li :if={Roles.can_edit_company?(@current_scope.user.role)}>
                Share that link, or add the chat box to your website from the
                <.link navigate={~p"/company"}>Company</.link> page.
              </li>
              <li :if={Roles.can_edit_company?(@current_scope.user.role)}>
                Invite the people who will answer from the <.link navigate={~p"/team"}>Team</.link>
                page.
              </li>
            </ol>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :title, :string, required: true
  attr :chats, :list, required: true
  attr :open, :map, required: true
  attr :scope, :map, required: true
  slot :note

  defp chat_links(assigns) do
    ~H"""
    <ul :if={@chats != []} aria-labelledby={@title}>
      <li :for={chat <- @chats} id={"chat-#{chat.id}"}>
        <.link patch={~p"/inbox/#{chat}"} aria-current={@open && @open.id == chat.id && "true"}>
          <span class="chat-list-top">
            <strong>{Chat.label(chat)}</strong>
            <span class="quiet">{clock(chat.last_message_at, @scope.company)}</span>
          </span>
          <span class="chat-list-preview">{chat.preview}</span>
          <span :if={@note != []} class="chat-list-preview">{render_slot(@note, chat)}</span>
          <span :if={chat.waiting_since} class="tag-waiting">Needs a reply</span>
        </.link>
      </li>
    </ul>
    """
  end

  attr :chat, :map, required: true
  attr :draft, :map, required: true
  attr :staff, :map, required: true
  attr :mine?, :boolean, required: true

  # Someone who loses a chat while typing keeps the box, without the button.
  # With nothing typed it is hidden, not left out. After a lost connection the
  # browser can then still hand back text that never reached the server.
  defp reply_form(assigns) do
    ~H"""
    <form
      id={"reply-form-#{@chat.id}"}
      class="composer"
      hidden={not @mine? and @draft["body"] in [nil, ""]}
      phx-change="draft"
      phx-submit="send"
      phx-auto-recover="recover_draft"
    >
      <input type="hidden" name="reply[client_id]" value={@draft["client_id"]} />
      <label for={"reply-body-#{@chat.id}"} class="sr-only">Reply to {Chat.label(@chat)}</label>
      <textarea
        id={"reply-body-#{@chat.id}"}
        name="reply[body]"
        class="field"
        rows="2"
        maxlength={Message.max_length()}
        placeholder="Type a reply"
        phx-debounce="300"
        phx-hook="ReplyBox"
        data-staff={@staff.id}
        required
      >{Phoenix.HTML.Form.normalize_value("textarea", @draft["body"])}</textarea>
      <.button :if={@mine?} variant="primary">Send</.button>
    </form>
    """
  end

  attr :chat, :map, required: true
  attr :online, :any, required: true
  attr :away, :map, required: true

  # Counts down on screen. It is hidden from screen readers, which would read
  # out every second. The text beside it says that the person is offline.
  defp moves_on(assigns) do
    ~H"""
    <span
      :if={@chat.agent_id && @away[@chat.agent_id] && not MapSet.member?(@online, @chat.agent_id)}
      class="moves-on"
      aria-hidden="true"
    >
      Moves on in <span data-until={DateTime.to_iso8601(@away[@chat.agent_id])}>0:30</span>
    </span>
    """
  end

  defp sender(%{sender: :customer}, chat, _scope), do: Chat.label(chat)

  defp sender(%{user: user}, _chat, scope),
    do: if(user.id == scope.user.id, do: "You", else: User.first_name(user))

  defp mine?(chat, scope), do: chat.agent_id == scope.user.id

  defp holder_text(%{status: :queued}, _online), do: "Waiting in the queue"
  defp holder_text(%{status: :closed}, _online), do: "Closed"

  defp holder_text(%{agent: agent}, online) do
    name = User.first_name(agent)
    if MapSet.member?(online, agent.id), do: "#{name} has this chat", else: "#{name} is offline"
  end

  defp waiting_text(0), do: "Nobody is waiting for a reply"
  defp waiting_text(1), do: "1 customer is waiting for a reply"
  defp waiting_text(count), do: "#{count} customers are waiting for a reply"

  defp clock(time, company) do
    time = DateTime.shift_zone!(time, company.time_zone)
    today = company.time_zone |> DateTime.now!() |> DateTime.to_date()

    if DateTime.to_date(time) == today,
      do: Calendar.strftime(time, "%H:%M"),
      else: Calendar.strftime(time, "%-d %b, %H:%M")
  end
end
