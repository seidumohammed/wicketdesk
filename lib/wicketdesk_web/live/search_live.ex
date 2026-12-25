defmodule WicketdeskWeb.SearchLive do
  @moduledoc "Finds old chats. The address holds the search, so Back works."
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.Clock

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Chats.Chat
  alias Wicketdesk.{Chats, Search}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket, page_title: "Search", tags: Chats.known_tags(socket.assigns.current_scope))}
  end

  @impl true
  def handle_params(%{"tag" => tag}, _uri, socket) when is_binary(tag) do
    {:noreply,
     assign(socket, q: "", tag: tag, found: Search.tagged(socket.assigns.current_scope, tag))}
  end

  def handle_params(params, _uri, socket) do
    q = if is_binary(params["q"]), do: params["q"], else: ""

    {:noreply,
     assign(socket, q: q, tag: nil, found: Search.chats(socket.assigns.current_scope, q))}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    path = if String.trim(q) == "", do: ~p"/search", else: ~p"/search?#{[q: q]}"
    # Every letter would otherwise be a step for the Back button.
    {:noreply, push_patch(socket, to: path, replace: true)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:search}>
      <.header>Search</.header>
      <form id="search-form" role="search" phx-change="search" phx-submit="search">
        <label for="q">Words in a message or note, a name, a contact or a tag</label>
        <input
          type="search"
          id="q"
          name="q"
          value={@q}
          class="field"
          maxlength="200"
          autocomplete="off"
          phx-debounce="300"
        />
      </form>

      <ul :if={@tags != []} class="chips mt-3" aria-label="Tags">
        <li :for={tag <- @tags}>
          <.link patch={~p"/search?#{[tag: tag]}"} aria-current={@tag == tag && "true"}>{tag}</.link>
        </li>
      </ul>

      <p id="found" class="mt-5" role="status">{found_text(@found, @q, @tag)}</p>
      <ul :if={@found != []} id="results" class="results">
        <li :for={hit <- @found} id={"result-#{hit.chat.id}"}>
          <.link navigate={~p"/inbox/#{hit.chat}"}>
            <span class="chat-list-top">
              <strong>{Chat.label(hit.chat)}</strong>
              <span class="quiet">{clock(hit.at, @current_scope.company)}</span>
            </span>
            <span :if={hit.kind == :note} class="note-label">Private note</span>
            <span :if={hit.parts != []} class="snippet-text" phx-no-format><.part :for={{kind, text} <- hit.parts} kind={kind} text={text} /></span>
            <span class="quiet">{state(hit.chat)}</span>
          </.link>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  attr :kind, :atom, required: true
  attr :text, :string, required: true

  defp part(%{kind: :found} = assigns), do: ~H"<mark>{@text}</mark>"
  defp part(assigns), do: ~H"{@text}"

  defp found_text(_found, "", nil), do: nil
  defp found_text([], _q, _tag), do: "Nothing was found."
  defp found_text([_], _q, _tag), do: "1 chat was found."

  defp found_text(found, _q, _tag) do
    if length(found) >= Search.most(),
      do: "These are the newest #{Search.most()} chats. More words will find fewer.",
      else: "#{length(found)} chats were found."
  end

  defp state(%{status: :closed}), do: "Closed"
  defp state(%{status: :queued}), do: "In the queue"
  defp state(%{agent: agent}), do: "#{User.first_name(agent)} has this chat"
end
