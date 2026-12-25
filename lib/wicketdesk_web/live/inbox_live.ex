defmodule WicketdeskWeb.InboxLive do
  @moduledoc """
  The shared inbox: the queue, a list of chats, and one of them open.

  Only the person who has a chat can reply. Everyone else can read it and
  take it.

  A reply gets its ID before it is sent. If the connection drops and the
  browser offers the same text again, the ID shows whether it was saved.
  """
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.Clock
  import WicketdeskWeb.InboxParts
  import WicketdeskWeb.Links, only: [linked: 1]

  alias Wicketdesk.Accounts.{Roles, User}
  alias Wicketdesk.{Assignments, Chats, Companies, OpeningHours, Presence}
  alias Wicketdesk.Chats.{Chat, Message, Note}
  alias Wicketdesk.Companies.SavedReply

  @typing_every 2_000
  @typing_shown 4_000
  @most_closed 50
  # Longer lists make every update slow, and nobody reads that far.
  @most_queued 50
  @most_team 50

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
     |> assign(
       chat: nil,
       drafts: %{},
       note_drafts: %{},
       mode: :reply,
       pass: %{},
       typing: nil,
       typing_timer: nil,
       typed_at: nil
     )
     |> assign(news_chats: %{}, pausing?: false)
     |> assign(first_seq: 1, last_seq: 0, news: nil, now: DateTime.utc_now())
     |> assign(settings: Assignments.settings(scope))
     |> assign(online: Presence.online_ids(scope.company.id))
     |> assign(away: Assignments.away_deadlines(scope))
     |> assign(saved_replies: Companies.list_saved_replies(scope), hours_timer: nil)
     |> assign(colleagues: [], history: [], ratings: %{}, known_tags: [])
     |> check_hours()
     |> stream_configure(:messages, dom_id: &item_id/1)
     |> stream(:messages, [])
     |> assign_chats(Chats.list_chats(scope))}
  end

  defp item_id(%Note{id: id}), do: "note-#{id}"
  defp item_id(%Message{id: id}), do: "message-#{id}"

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

    socket
    |> assign(chat: chat, mode: :reply, pass: new_pass())
    |> assign(drafts: Map.put_new_lazy(socket.assigns.drafts, chat.id, &new_draft/0))
    |> assign(note_drafts: Map.put_new_lazy(socket.assigns.note_drafts, chat.id, &new_draft/0))
    |> assign(known_tags: Chats.known_tags(socket.assigns.current_scope))
    |> read_details()
    |> read_messages()
  end

  defp read_messages(%{assigns: %{current_scope: scope, chat: chat}} = socket) do
    messages = Chats.recent_messages(scope, chat)

    socket
    |> assign(first_seq: hd(messages).seq, last_seq: List.last(messages).seq)
    |> stream(:messages, Chats.with_notes(scope, chat, messages), reset: true)
  end

  # Who has had the chat, and who could have it next.
  defp read_details(%{assigns: %{current_scope: scope, chat: chat}} = socket),
    do:
      socket
      |> assign(history: Chats.history(scope, chat), ratings: Chats.ratings(scope, chat))
      |> read_colleagues()

  defp read_colleagues(%{assigns: %{chat: chat, current_scope: scope}} = socket) do
    mine? = chat != nil and mine?(chat, scope)
    assign(socket, colleagues: if(mine?, do: Assignments.free_colleagues(scope), else: []))
  end

  # Opening and closing need no news from anyone, only the time.
  defp check_hours(socket) do
    company = Companies.get_company(socket.assigns.current_scope)
    if socket.assigns.hours_timer, do: Process.cancel_timer(socket.assigns.hours_timer)
    change = connected?(socket) && OpeningHours.next_change(company)

    timer =
      change &&
        Process.send_after(
          self(),
          :hours_passed,
          max(DateTime.diff(change, DateTime.utc_now(), :millisecond), 0) + 50
        )

    scope = %{socket.assigns.current_scope | company: company}
    opens_at = OpeningHours.next_opening(company)
    assign(socket, current_scope: scope, opens_at: opens_at, hours_timer: timer || nil)
  end

  ## Live updates

  @impl true
  def handle_info({:chat, chat}, socket) do
    socket = assign(socket, news_chats: add_news(socket.assigns.news_chats, chat))
    {:noreply, if(socket.assigns.pausing?, do: socket, else: show_news(socket))}
  end

  def handle_info(:pause_over, socket) do
    socket = assign(socket, pausing?: false)
    {:noreply, if(socket.assigns.news_chats == %{}, do: socket, else: show_news(socket))}
  end

  def handle_info({:note, note}, socket), do: {:noreply, receive_note(socket, note)}

  def handle_info({:rated, id}, %{assigns: %{chat: %{id: id}}} = socket),
    do: {:noreply, read_details(socket)}

  def handle_info({:rated, _other_chat}, socket), do: {:noreply, socket}

  def handle_info({:deleted, id}, socket) do
    socket =
      socket
      |> assign(news_chats: Map.delete(socket.assigns.news_chats, id))
      |> assign_chats(Enum.reject(socket.assigns.chats, &(&1.id == id)))

    if match?(%{id: ^id}, socket.assigns.chat) do
      {:noreply,
       socket |> put_flash(:info, "This chat was deleted.") |> push_patch(to: ~p"/inbox")}
    else
      {:noreply, read_colleagues(socket)}
    end
  end

  # The same news, for the customer's screen.
  def handle_info(:deleted, socket), do: {:noreply, socket}

  def handle_info(:hours_passed, socket), do: {:noreply, check_hours(socket)}

  # For the customer's screen. This page gets the same news as a `:chat`.
  def handle_info({:holder, _holder}, socket), do: {:noreply, socket}

  def handle_info(:company_changed, socket) do
    scope = socket.assigns.current_scope

    {:noreply,
     socket
     |> assign(settings: Assignments.settings(scope), away: Assignments.away_deadlines(scope))
     |> assign(saved_replies: Companies.list_saved_replies(scope))
     |> check_hours()
     |> read_colleagues()}
  end

  def handle_info(%{event: "presence_diff"}, socket) do
    company_id = socket.assigns.current_scope.company.id
    {:noreply, socket |> assign(online: Presence.online_ids(company_id)) |> read_colleagues()}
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

  # Every change to any chat reaches every open inbox. The first is shown at
  # once. Those that follow closely are shown together, so that a rush of
  # customers does not make each inbox draw its lists again for each of them.
  defp show_news(socket) do
    %{news_chats: news, known_chats: before} = socket.assigns
    socket = news |> Map.values() |> Enum.reduce(socket, &show_chat(&2, &1))
    pause = Application.fetch_env!(:wicketdesk, :inbox_pause_ms)
    if pause > 0, do: Process.send_after(self(), :pause_over, pause)

    socket
    |> assign_chats(Map.values(socket.assigns.known_chats))
    |> assign(news_chats: %{}, pausing?: pause > 0)
    |> recount(before)
  end

  defp add_news(chats, chat), do: Map.put(chats, chat.id, newer(chats[chat.id], chat))

  # Every change raises one of these numbers, so a lower one is old news.
  defp newer(nil, chat), do: chat

  defp newer(known, chat) do
    if old_news?(known, chat),
      do: known,
      else: %{chat | preview: chat.preview || known.preview}
  end

  defp old_news?(known, chat),
    do: known.last_seq > chat.last_seq or known.version > chat.version

  defp show_chat(socket, chat) do
    known = socket.assigns.known_chats[chat.id]

    if known && old_news?(known, chat) do
      socket
    else
      chat = newer(known, chat)

      socket
      |> assign(known_chats: Map.put(socket.assigns.known_chats, chat.id, chat))
      |> tell_about_new_chat(known, chat)
      |> refresh_open_chat(chat)
    end
  end

  defp tell_about_new_chat(socket, known, chat) do
    me = socket.assigns.current_scope.user.id
    mine? = &match?(%{agent_id: ^me}, &1)

    cond do
      mine?.(chat) and not mine?.(known) -> assign(socket, news: "#{Chat.label(chat)} is yours")
      mine?.(known) and not mine?.(chat) -> assign(socket, news: nil)
      true -> socket
    end
  end

  defp refresh_open_chat(%{assigns: %{chat: %{id: id} = shown}} = socket, %{id: id} = chat) do
    # The person may have moved the chat themselves since this was sent.
    cond do
      old_news?(shown, chat) -> socket
      chat.version == shown.version -> assign(socket, chat: chat)
      true -> socket |> assign(chat: chat) |> read_details()
    end
  end

  defp refresh_open_chat(socket, _other_chat), do: socket

  # Any chat that moves changes how much room a colleague has.
  defp recount(socket, before) do
    versions = &Map.new(&1, fn {id, chat} -> {id, chat.version} end)

    if versions.(before) == versions.(socket.assigns.known_chats),
      do: socket,
      else: read_colleagues(socket)
  end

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

  # A note belongs after a certain message. If that is not the newest one here,
  # something was missed or overtaken, so read everything again.
  defp receive_note(%{assigns: %{chat: %{id: id}}} = socket, %{chat_id: id} = note) do
    if note.after_seq == socket.assigns.last_seq,
      do: stream_insert(socket, :messages, note),
      else: read_messages(socket)
  end

  defp receive_note(socket, _other_chat), do: socket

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

    chats = Enum.reject(chats, &(&1.status == :closed)) ++ closed

    assign(socket,
      chats: chats,
      known_chats: Map.new(chats, &{&1.id, &1}),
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

  defp most_queued, do: @most_queued
  defp most_team, do: @most_team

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

  def handle_event("set_mode", %{"mode" => mode}, socket) do
    {:noreply, assign(socket, mode: if(mode == "note", do: :note, else: :reply))}
  end

  def handle_event("draft", %{"reply" => reply}, socket) do
    {:noreply, socket |> tell_typing() |> keep_draft(:drafts, reply)}
  end

  # The customer does not see "is typing" for something they will never get.
  def handle_event("draft", %{"note" => note}, socket) do
    {:noreply, keep_draft(socket, :note_drafts, note)}
  end

  # The browser sends this after a reconnect, with whatever was in the box.
  # That may be text that was saved just before the connection was lost.
  def handle_event("recover_draft", %{"reply" => reply}, socket) do
    if Chats.sent?(socket.assigns.current_scope, socket.assigns.chat, reply["client_id"]),
      do: {:noreply, clear_draft(socket, :drafts)},
      else: {:noreply, keep_draft(socket, :drafts, reply)}
  end

  def handle_event("recover_draft", %{"note" => note}, socket) do
    if Chats.noted?(socket.assigns.current_scope, socket.assigns.chat, note["client_id"]),
      do: {:noreply, clear_draft(socket, :note_drafts)},
      else: {:noreply, socket |> keep_draft(:note_drafts, note) |> show_kept_note(note)}
  end

  def handle_event("send_note", %{"note" => note}, socket) do
    %{current_scope: scope, chat: chat} = socket.assigns

    case Chats.add_note(scope, chat, note) do
      # The note itself arrives with the news for the whole team.
      {:ok, _note} ->
        {:noreply, socket |> clear_flash() |> clear_draft(:note_drafts)}

      {:error, reason} ->
        socket = keep_draft(socket, :note_drafts, note)

        if match?(%{errors: [body: {_, [validation: :required]}]}, reason),
          do: {:noreply, socket},
          else: {:noreply, put_flash(socket, :error, "Your note was not saved.")}
    end
  end

  def handle_event("use_saved_reply", %{"id" => id}, socket) do
    case Companies.get_saved_reply(socket.assigns.current_scope, id) do
      {:ok, reply} ->
        chat = socket.assigns.chat
        text = SavedReply.fill(reply, chat.customer_name)
        {:noreply, push_event(socket, "insert_text", %{id: "reply-body-#{chat.id}", text: text})}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Someone deleted this reply.")}
    end
  end

  def handle_event("add_tag", %{"tag" => text}, socket) do
    {:noreply, change_tags(socket, &Chats.add_tag(&1, &2, text))}
  end

  def handle_event("remove_tag", %{"tag" => tag}, socket) do
    {:noreply, change_tags(socket, &Chats.remove_tag(&1, &2, tag))}
  end

  def handle_event("pass_changed", %{"pass" => pass}, socket) do
    {:noreply, assign(socket, pass: Map.merge(socket.assigns.pass, pass))}
  end

  def handle_event("pass", %{"pass" => pass}, socket) do
    pass = Map.merge(socket.assigns.pass, pass)
    socket = assign(socket, pass: pass)
    colleague = Enum.find(socket.assigns.colleagues, &(to_string(&1.id) == pass["to"]))

    note =
      if String.trim(pass["note"]) != "",
        do: %{"client_id" => pass["client_id"], "body" => pass["note"]}

    if colleague do
      give = &Assignments.pass(&1, &2, colleague.id, note)
      {:noreply, socket |> move(give, &not_passed/2) |> read_colleagues()}
    else
      {:noreply, put_flash(socket, :error, not_passed(:away, socket))}
    end
  end

  # The page moves on when the news of it arrives, like everyone else's.
  def handle_event("delete_chat", _params, socket) do
    case Chats.delete(socket.assigns.current_scope, socket.assigns.chat) do
      {:ok, _chat} -> {:noreply, socket}
      {:error, _} -> {:noreply, put_flash(socket, :error, "This chat was not deleted.")}
    end
  end

  def handle_event("send_reply", %{"reply" => reply}, socket) do
    %{current_scope: scope, chat: chat} = socket.assigns

    case Chats.send_from_staff(scope, chat, reply) do
      {:ok, message} ->
        {:noreply, socket |> clear_flash() |> receive_message(message) |> clear_draft(:drafts)}

      {:error, %Ecto.Changeset{errors: errors}} ->
        socket = keep_draft(socket, :drafts, reply)

        case errors[:body] do
          {_, [validation: :required]} -> {:noreply, socket}
          _ -> {:noreply, put_flash(socket, :error, not_sent())}
        end

      {:error, :moved} ->
        text = "This chat has moved, so your reply was not sent. Your text is still here."

        {:noreply,
         socket |> keep_draft(:drafts, reply) |> read_chat_again() |> put_flash(:error, text)}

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
         |> stream(:messages, Enum.reverse(Chats.with_notes(scope, chat, earlier, first)), at: 0)}
    end
  end

  defp move(socket, action, explain) do
    case action.(socket.assigns.current_scope, socket.assigns.chat) do
      {:ok, chat} ->
        socket |> clear_flash() |> assign(chat: chat, pass: new_pass()) |> read_details()

      {:error, reason} ->
        socket |> read_chat_again() |> put_flash(:error, explain.(reason, socket))
    end
  end

  # The screen was out of date, so show who has the chat now.
  defp read_chat_again(socket) do
    case Chats.get_chat(socket.assigns.current_scope, socket.assigns.chat.id) do
      {:ok, chat} -> socket |> assign(chat: chat) |> read_details()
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

  defp not_passed(:changed, _socket), do: "This chat has moved, so it was not passed on."
  defp not_passed(:full, _socket), do: "Your colleague has no room any more. Choose someone else."
  defp not_passed(:away, _socket), do: "Your colleague has just left. Choose someone else."
  defp not_passed(_reason, _socket), do: "This chat was not passed on."

  defp change_tags(socket, change) do
    case change.(socket.assigns.current_scope, socket.assigns.chat) do
      {:ok, chat} -> socket |> clear_flash() |> assign(chat: chat)
      {:error, message} when is_binary(message) -> put_flash(socket, :error, message)
      {:error, _} -> put_flash(socket, :error, "The tags were not changed.")
    end
  end

  defp new_pass, do: %{"client_id" => Ecto.UUID.generate(), "to" => nil, "note" => ""}

  defp not_sent do
    "Your reply was not sent. It can have at most #{Message.max_length()} characters."
  end

  defp new_draft, do: %{"client_id" => Ecto.UUID.generate(), "body" => ""}

  # `drafts` is `:drafts` for replies or `:note_drafts` for private notes.
  defp keep_draft(socket, drafts, %{"client_id" => id, "body" => body}) do
    id = if match?({:ok, _}, Ecto.UUID.cast(id)), do: id, else: Ecto.UUID.generate()
    put_draft(socket, drafts, %{"client_id" => id, "body" => body})
  end

  # LiveView never changes a box the person is typing in, so the page is told
  # to empty it.
  defp clear_draft(socket, drafts) do
    kind = if drafts == :drafts, do: "reply", else: "note"

    socket
    |> put_draft(drafts, new_draft())
    |> push_event("text_saved", %{id: "#{kind}-body-#{socket.assigns.chat.id}"})
  end

  defp put_draft(socket, drafts, draft) do
    assign(socket, drafts, Map.put(socket.assigns[drafts], socket.assigns.chat.id, draft))
  end

  # A recovered note must be seen, unless there is also a reply to finish.
  defp show_kept_note(socket, %{"body" => body}) do
    reply = socket.assigns.drafts[socket.assigns.chat.id]["body"]
    if body != "" and reply in [nil, ""], do: assign(socket, mode: :note), else: socket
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
            <li :for={chat <- Enum.take(@queue, most_queued())} id={"queued-#{chat.id}"}>
              <.link patch={~p"/inbox/#{chat}"} aria-current={@chat && @chat.id == chat.id && "true"}>
                <strong>{Chat.label(chat)}</strong>
                <span data-since={DateTime.to_iso8601(chat.queued_at)}>
                  {clock(chat.queued_at, @current_scope.company)}
                </span>
              </.link>
            </li>
          </ol>
          <p :if={length(@queue) > most_queued()} id="queue-more" class="quiet">
            and {length(@queue) - most_queued()} more
          </p>
          <p :if={@opens_at} id="closed-now" class="closed-now">
            Closed until {soon(@opens_at, @current_scope.company)}. New chats wait here.
          </p>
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
            <.chat_links
              title="team-title"
              chats={Enum.take(@team, most_team())}
              open={@chat}
              scope={@current_scope}
            >
              <:note :let={chat}>
                {holder_text(chat, @online)}
                <.moves_on chat={chat} online={@online} away={@away} />
              </:note>
            </.chat_links>
            <p :if={length(@team) > most_team()} id="team-more" class="quiet p-4">
              and {length(@team) - most_team()} more. Search finds them.
            </p>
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
            <button
              type="button"
              class="button about-toggle"
              aria-expanded="false"
              aria-controls="about"
              phx-click={
                JS.toggle_class("about-open", to: "#about")
                |> JS.toggle_attribute({"aria-expanded", "true", "false"})
              }
            >
              Details
            </button>
          </header>
          <div class="conversation-body">
            <div class="conversation-main">
              <div
                id={"scroll-#{@chat.id}"}
                class="chat-scroll"
                phx-hook="StayAtEnd"
                role="log"
                tabindex="0"
                aria-label="Messages"
              >
                <.button :if={@first_seq > 1} type="button" phx-click="show_earlier">
                  Show earlier messages
                </.button>
                <ol id={"messages-#{@chat.id}"} class="messages" phx-update="stream">
                  <li
                    :for={{id, message} <- @streams.messages}
                    id={id}
                    class={item_class(message)}
                  >
                    <p class="message-who">
                      {sender(message, @chat, @current_scope)}
                      <span :if={is_struct(message, Note)} class="note-label">
                        Only your team can see this
                      </span>
                    </p>
                    <p class="bubble">{linked(message.body)}</p>
                    <p class="message-note">{clock(message.inserted_at, @current_scope.company)}</p>
                  </li>
                </ol>
              </div>
              <p class="typing" aria-live="polite">{@typing}</p>
              <.writing
                chat={@chat}
                scope={@current_scope}
                mode={@mode}
                reply={@drafts[@chat.id]}
                note={@note_drafts[@chat.id]}
                mine?={mine?(@chat, @current_scope)}
                saved_replies={@saved_replies}
              />
            </div>
            <.about
              chat={@chat}
              scope={@current_scope}
              mine?={mine?(@chat, @current_scope)}
              history={@history}
              ratings={@ratings}
              known_tags={@known_tags}
              colleagues={@colleagues}
              pass={@pass}
            />
          </div>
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
          <span :for={tag <- chat.tags} class="tag">{tag}</span>
        </.link>
      </li>
    </ul>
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

  defp item_class(%Note{}), do: "message private-note"
  defp item_class(%{sender: :staff}), do: "message from-staff message-own"
  defp item_class(%{sender: :customer}), do: "message from-customer"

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
end
