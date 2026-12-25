defmodule WicketdeskWeb.SavedRepliesLive do
  use WicketdeskWeb, :live_view

  alias Wicketdesk.Chats.Message
  alias Wicketdesk.Companies
  alias Wicketdesk.Companies.SavedReply

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Companies.subscribe(socket.assigns.current_scope)
    {:ok, socket |> assign(page_title: "Saved replies") |> load() |> edit(%SavedReply{})}
  end

  @impl true
  def handle_info(:company_changed, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("check", %{"saved_reply" => attrs}, socket) do
    changeset = SavedReply.changeset(socket.assigns.reply, attrs)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("save", %{"saved_reply" => attrs}, socket) do
    case Companies.save_reply(socket.assigns.current_scope, socket.assigns.reply, attrs) do
      {:ok, _reply} ->
        {:noreply, socket |> load() |> edit(%SavedReply{}) |> put_flash(:info, "Reply saved.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, reason} ->
        {:noreply, socket |> load() |> put_flash(:error, not_saved(reason))}
    end
  end

  def handle_event("edit", %{"id" => id}, socket) do
    case Companies.get_saved_reply(socket.assigns.current_scope, id) do
      {:ok, reply} -> {:noreply, edit(socket, reply)}
      {:error, reason} -> {:noreply, socket |> load() |> put_flash(:error, not_saved(reason))}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, edit(socket, %SavedReply{})}

  def handle_event("delete", %{"id" => id}, socket) do
    case Companies.delete_saved_reply(socket.assigns.current_scope, id) do
      {:ok, reply} ->
        socket =
          if socket.assigns.reply.id == reply.id, do: edit(socket, %SavedReply{}), else: socket

        {:noreply, load(socket)}

      {:error, reason} ->
        {:noreply, socket |> load() |> put_flash(:error, not_saved(reason))}
    end
  end

  defp load(socket),
    do: assign(socket, replies: Companies.list_saved_replies(socket.assigns.current_scope))

  defp edit(socket, reply),
    do: assign(socket, reply: reply, form: to_form(SavedReply.changeset(reply, %{}), action: nil))

  defp not_saved(:full), do: "The list is full. Delete a reply first."
  defp not_saved(:not_found), do: "Someone deleted this reply."
  defp not_saved(_), do: "You can no longer change saved replies."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:company}>
      <.header>
        Saved replies
        <:subtitle>
          Your team can put these into the reply box and change them before sending.
        </:subtitle>
      </.header>
      <div class="grid items-start gap-6 lg:grid-cols-[1fr_24rem]">
        <section class="panel" aria-labelledby="replies-title">
          <h2 id="replies-title">Your replies</h2>
          <p :if={@replies == []} class="quiet">There are none yet.</p>
          <ul :if={@replies != []} id="replies" class="rows">
            <li :for={reply <- @replies} id={"reply-#{reply.id}"}>
              <div class="min-w-0">
                <p class="font-bold break-words">{reply.name}</p>
                <p class="quiet break-words whitespace-pre-line">{reply.body}</p>
              </div>
              <div class="flex gap-2">
                <.button phx-click="edit" phx-value-id={reply.id} aria-label={"Edit #{reply.name}"}>
                  Edit
                </.button>
                <.button
                  phx-click="delete"
                  phx-value-id={reply.id}
                  data-confirm={"Delete the reply \"#{reply.name}\"?"}
                  aria-label={"Delete #{reply.name}"}
                >
                  Delete
                </.button>
              </div>
            </li>
          </ul>
        </section>

        <section class="panel" aria-labelledby="edit-title">
          <h2 id="edit-title">{if @reply.id, do: "Edit reply", else: "New reply"}</h2>
          <.form
            for={@form}
            id={"saved-reply-form-#{@reply.id || "new"}"}
            phx-change="check"
            phx-submit="save"
            class="stack"
          >
            <.input
              field={@form[:name]}
              label="Name"
              hint="Only your team sees this."
              maxlength="60"
              phx-debounce="blur"
              required
            />
            <.input
              field={@form[:body]}
              type="textarea"
              label="Text"
              hint="{name} becomes the customer's name, or the word there if they gave none."
              rows="6"
              maxlength={Message.max_length()}
              phx-debounce="blur"
              required
            />
            <div class="flex gap-2">
              <.button variant="primary" phx-disable-with="Saving">Save</.button>
              <.button :if={@reply.id} type="button" phx-click="cancel">Cancel</.button>
            </div>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
