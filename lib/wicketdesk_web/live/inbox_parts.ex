defmodule WicketdeskWeb.InboxParts do
  @moduledoc "The writing area and the details of a chat, for `WicketdeskWeb.InboxLive`."
  use WicketdeskWeb, :html

  import WicketdeskWeb.Clock

  alias Wicketdesk.Accounts.{Roles, User}
  alias Wicketdesk.Chats.{Chat, Message}

  attr :chat, :map, required: true
  attr :scope, :map, required: true
  attr :mode, :atom, required: true
  attr :reply, :map, required: true
  attr :note, :map, required: true
  attr :mine?, :boolean, required: true
  attr :saved_replies, :list, required: true

  # Replies and notes have separate boxes with separate drafts, so changing
  # from one to the other can never turn a private note into a reply.
  def writing(assigns) do
    ~H"""
    <div class={["writing", @mode == :note && "writing-note"]}>
      <div class="modes" role="group" aria-label="What to write">
        <button
          :for={{mode, label} <- [reply: "Reply", note: "Private note"]}
          type="button"
          id={"mode-#{mode}"}
          aria-pressed={to_string(@mode == mode)}
          phx-click="set_mode"
          phx-value-mode={mode}
        >
          {label}
        </button>
        <details
          :if={@mode == :reply and @mine?}
          id={"saved-replies-#{@chat.id}"}
          class="saved-replies"
          phx-click-away={JS.remove_attribute("open")}
          phx-window-keydown={JS.remove_attribute("open", to: "#saved-replies-#{@chat.id}")}
          phx-key="Escape"
        >
          <summary>Saved replies</summary>
          <div>
            <button
              :for={reply <- @saved_replies}
              type="button"
              phx-click={
                JS.push("use_saved_reply")
                |> JS.remove_attribute("open", to: "#saved-replies-#{@chat.id}")
              }
              phx-value-id={reply.id}
            >
              <strong>{reply.name}</strong>
              <span class="quiet">{reply.body}</span>
            </button>
            <p :if={@saved_replies == []} class="quiet">There are no saved replies yet.</p>
            <.link
              :if={Roles.can_edit_saved_replies?(@scope.user.role)}
              navigate={~p"/company/replies"}
            >
              Change saved replies
            </.link>
          </div>
        </details>
      </div>

      <.box
        kind="reply"
        chat={@chat}
        draft={@reply}
        staff={@scope.user}
        label={"Reply to #{Chat.label(@chat)}"}
        placeholder="Type a reply"
        button={@mine? && "Send"}
        hidden={@mode != :reply or (not @mine? and @reply["body"] in [nil, ""])}
      />
      <p :if={@mode == :reply and not @mine?} class="not-yours quiet">
        {if @chat.status == :closed,
          do: "Open this chat again to reply.",
          else: "Take this chat to reply."}
      </p>

      <.box
        kind="note"
        chat={@chat}
        draft={@note}
        staff={@scope.user}
        label={"Private note about #{Chat.label(@chat)}"}
        placeholder="Only your team can see this"
        button="Add note"
        hidden={@mode != :note}
      />
    </div>
    """
  end

  attr :kind, :string, required: true
  attr :chat, :map, required: true
  attr :draft, :map, required: true
  attr :staff, :map, required: true
  attr :label, :string, required: true
  attr :placeholder, :string, required: true
  attr :button, :any, required: true
  attr :hidden, :boolean, required: true

  # Someone who loses a chat while typing keeps the box, without the button.
  # An empty box is hidden, not left out. After a lost connection the browser
  # can then still hand back text that never reached the server.
  defp box(assigns) do
    ~H"""
    <form
      id={"#{@kind}-form-#{@chat.id}"}
      class="composer"
      hidden={@hidden}
      phx-change="draft"
      phx-submit={"send_#{@kind}"}
      phx-auto-recover="recover_draft"
    >
      <input type="hidden" name={"#{@kind}[client_id]"} value={@draft["client_id"]} />
      <label for={"#{@kind}-body-#{@chat.id}"} class="sr-only">{@label}</label>
      <textarea
        id={"#{@kind}-body-#{@chat.id}"}
        name={"#{@kind}[body]"}
        class="field"
        rows="2"
        maxlength={Message.max_length()}
        placeholder={@placeholder}
        phx-debounce="300"
        phx-hook="WritingBox"
        data-kind={@kind}
        data-staff={@staff.id}
        required
      >{Phoenix.HTML.Form.normalize_value("textarea", @draft["body"])}</textarea>
      <.button :if={@button} variant="primary">{@button}</.button>
    </form>
    """
  end

  attr :chat, :map, required: true
  attr :scope, :map, required: true
  attr :mine?, :boolean, required: true
  attr :history, :list, required: true
  attr :ratings, :map, required: true
  attr :known_tags, :list, required: true
  attr :colleagues, :list, required: true
  attr :pass, :map, required: true

  def about(assigns) do
    ~H"""
    <aside id="about" class="about" aria-label={"About #{Chat.label(@chat)}"}>
      <p :if={@chat.customer_contact} class="contact">
        <strong>Email or phone</strong>
        <span id="contact">{@chat.customer_contact}</span>
      </p>

      <h3 id="tags-title">Tags</h3>
      <ul :if={@chat.tags != []} id="tags" class="chips" aria-labelledby="tags-title">
        <li :for={tag <- @chat.tags}>
          <.link navigate={~p"/search?#{[tag: tag]}"}>{tag}</.link>
          <button
            type="button"
            phx-click="remove_tag"
            phx-value-tag={tag}
            aria-label={"Remove the tag #{tag}"}
          >
            &times;
          </button>
        </li>
      </ul>
      <form
        id="tag-form"
        class="inline-form"
        phx-submit={JS.push("add_tag") |> JS.dispatch("wicketdesk:clear", to: "#tag-text")}
      >
        <label for="tag-text" class="sr-only">New tag</label>
        <input
          id="tag-text"
          name="tag"
          class="field"
          list="known-tags"
          maxlength={Chat.longest_tag()}
          placeholder="Add a tag"
          autocomplete="off"
          required
        />
        <datalist id="known-tags"><option :for={tag <- @known_tags} value={tag}></option></datalist>
        <.button>Add</.button>
      </form>

      <%= if @mine? do %>
        <h3 id="pass-title">Pass this chat on</h3>
        <p :if={@colleagues == []} class="quiet">No colleague is online with room for it.</p>
        <form
          :if={@colleagues != []}
          id="pass-form"
          class="stack"
          aria-labelledby="pass-title"
          phx-change="pass_changed"
          phx-submit="pass"
        >
          <div>
            <label for="pass-to">Colleague</label>
            <select id="pass-to" name="pass[to]" class="field">
              {Phoenix.HTML.Form.options_for_select(
                Enum.map(@colleagues, &{"#{&1.name} (#{&1.held}/#{&1.limit})", &1.id}),
                @pass["to"]
              )}
            </select>
          </div>
          <div>
            <label for="pass-note">Private note for them (optional)</label>
            <textarea
              id="pass-note"
              name="pass[note]"
              class="field"
              rows="2"
              maxlength={Message.max_length()}
              phx-debounce="300"
            >{Phoenix.HTML.Form.normalize_value("textarea", @pass["note"])}</textarea>
          </div>
          <.button>Pass on</.button>
        </form>
      <% end %>

      <h3 id="history-title">History</h3>
      <ol id="history" class="history" aria-labelledby="history-title">
        <li :for={event <- @history}>
          <span class="quiet">{clock(event.inserted_at, @scope.company)}</span>
          {event_text(event)}
          <span :if={rating = @ratings[event.version]} class="rated">
            Rated {if rating.good, do: "good", else: "not good"}<span :if={rating.comment}>: {rating.comment}</span>
          </span>
        </li>
      </ol>

      <details
        :if={Roles.can_delete_chats?(@scope.user.role)}
        id={"delete-chat-#{@chat.id}"}
        class="delete-chat"
      >
        <summary>Delete this chat</summary>
        <p>
          Messages, notes, contact details and history go for good, for everyone. This cannot be undone.
        </p>
        <.button class="button button-danger" phx-click="delete_chat">Delete for good</.button>
      </details>
    </aside>
    """
  end

  defp event_text(%{kind: :queued}), do: "Joined the queue"
  defp event_text(%{kind: :assigned} = event), do: "Given to #{name(event.agent)}"
  defp event_text(%{kind: :taken} = event), do: "Taken by #{name(event.agent)}"

  defp event_text(%{kind: :passed} = event),
    do: "Passed to #{name(event.agent)} by #{name(event.by)}"

  defp event_text(%{kind: :released}), do: "Back to the queue, account turned off"
  defp event_text(%{kind: :handed_over}), do: "Back to the queue, connection lost"
  defp event_text(%{kind: :closed} = event), do: "Closed by #{name(event.by)}"

  defp name(user), do: User.first_name(user)
end
