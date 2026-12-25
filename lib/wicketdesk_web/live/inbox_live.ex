defmodule WicketdeskWeb.InboxLive do
  @moduledoc """
  The shared inbox: a list of chats, and one of them open.

  A reply gets its ID before it is sent. If the connection drops and the
  browser offers the same text again, the ID shows whether it was saved.
  """
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.Links, only: [linked: 1]

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.{Chat, Message}
  alias Wicketdesk.Limits

  @typing_every 2_000
  @typing_shown 4_000

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    if connected?(socket), do: Chats.subscribe_inbox(scope)

    {:ok,
     socket
     |> assign(chat: nil, drafts: %{}, typing: nil, typing_timer: nil, typed_at: nil)
     |> assign(first_seq: 1, last_seq: 0)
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

    if known && known.last_seq > chat.last_seq do
      {:noreply, socket}
    else
      others = Enum.reject(socket.assigns.chats, &(&1.id == chat.id))
      {:noreply, assign_chats(socket, Chats.sort_chats([chat | others]))}
    end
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
    waiting = Enum.count(chats, & &1.waiting_since)
    title = if waiting > 0, do: "Inbox (#{waiting} waiting)", else: "Inbox"
    assign(socket, chats: chats, waiting: waiting, page_title: title)
  end

  ## Writing

  @impl true
  def handle_event(_event, _params, %{assigns: %{chat: nil}} = socket), do: {:noreply, socket}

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

    case Chats.send_from_staff(scope, chat.id, reply) do
      {:ok, message} ->
        {:noreply, socket |> clear_flash() |> receive_message(message) |> clear_draft()}

      {:error, %Ecto.Changeset{errors: errors}} ->
        socket = keep_draft(socket, reply)

        case errors[:body] do
          {_, [validation: :required]} -> {:noreply, socket}
          _ -> {:noreply, put_flash(socket, :error, not_sent())}
        end

      {:error, {:too_many, seconds}} ->
        text = "This demo has reached its limit. Wait #{Limits.in_words(seconds)}."
        {:noreply, socket |> keep_draft(reply) |> put_flash(:error, text)}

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
      <div class={["inbox", @chat && "inbox-open"]}>
        <section class="chat-list" aria-labelledby="chats-title">
          <h1 id="chats-title">Inbox</h1>
          <p class="quiet">{waiting_text(@waiting)}</p>
          <ul :if={@chats != []}>
            <li :for={chat <- @chats} id={"chat-#{chat.id}"}>
              <.link patch={~p"/inbox/#{chat}"} aria-current={@chat && @chat.id == chat.id && "true"}>
                <span class="chat-list-top">
                  <strong>{Chat.label(chat)}</strong>
                  <span class="quiet">{clock(chat.last_message_at, @current_scope.company)}</span>
                </span>
                <span class="chat-list-preview">{chat.preview}</span>
                <span :if={chat.waiting_since} class="tag-waiting">Needs a reply</span>
              </.link>
            </li>
          </ul>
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
            <h2 id="chat-title" tabindex="-1" phx-mounted={JS.focus()}>{Chat.label(@chat)}</h2>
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
          <.reply_form chat={@chat} draft={@drafts[@chat.id]} staff={@current_scope.user} />
        </section>

        <section :if={is_nil(@chat)} class="conversation conversation-empty">
          <p class="quiet">
            {if @chats == [],
              do: "No customer has written yet.",
              else: "Choose a chat to read and answer it."}
          </p>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :chat, :map, required: true
  attr :draft, :map, required: true
  attr :staff, :map, required: true

  defp reply_form(assigns) do
    ~H"""
    <form
      id={"reply-form-#{@chat.id}"}
      class="composer"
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
      <.button variant="primary">Send</.button>
    </form>
    """
  end

  defp sender(%{sender: :customer}, chat, _scope), do: Chat.label(chat)

  defp sender(%{user: user}, _chat, scope),
    do: if(user.id == scope.user.id, do: "You", else: User.first_name(user))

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
