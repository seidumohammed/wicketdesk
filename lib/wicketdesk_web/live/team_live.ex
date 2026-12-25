defmodule WicketdeskWeb.TeamLive do
  use WicketdeskWeb, :live_view

  alias Wicketdesk.Accounts.Roles
  alias Wicketdesk.{Companies, Presence}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Companies.subscribe(socket.assigns.current_scope)
      Presence.subscribe(socket.assigns.current_scope.company.id)
    end

    {:ok,
     socket
     |> assign(page_title: "Team", new_link: nil)
     |> assign(form: to_form(Companies.change_invitation(socket.assigns.current_scope)))
     |> load()}
  end

  # Another person changed something, so read it again.
  @impl true
  def handle_info(:company_changed, socket), do: {:noreply, load(socket)}
  def handle_info(%{event: "presence_diff"}, socket), do: {:noreply, assign_online(socket)}

  defp assign_online(socket),
    do: assign(socket, online: Presence.online_ids(socket.assigns.current_scope.company.id))

  @impl true
  def handle_event("check", %{"invitation" => attrs}, socket) do
    changeset = Companies.change_invitation(socket.assigns.current_scope, attrs)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("invite", %{"invitation" => attrs}, socket) do
    scope = socket.assigns.current_scope

    case Companies.invite(scope, attrs) do
      {:ok, {invitation, token}} ->
        {:noreply,
         socket
         |> clear_flash()
         |> assign(new_link: %{email: invitation.email, url: url(~p"/join?#{[token: token]}")})
         |> assign(form: to_form(Companies.change_invitation(scope)))
         |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, message(reason))}
    end
  end

  def handle_event("cancel_invitation", %{"id" => id}, socket) do
    socket.assigns.current_scope
    |> Companies.cancel_invitation(id)
    |> finish(assign(socket, new_link: nil), fn _ -> "Invitation cancelled." end)
  end

  def handle_event("change_role", %{"user_id" => id, "role" => role}, socket) do
    socket.assigns.current_scope
    |> Companies.change_role(id, role)
    |> finish(socket, &"#{&1.name} is now #{role_name(&1.role)}.")
  end

  def handle_event("turn_off", %{"id" => id}, socket) do
    socket.assigns.current_scope
    |> Companies.turn_off(id)
    |> finish(socket, &"#{&1.name} can no longer sign in.")
  end

  def handle_event("turn_on", %{"id" => id}, socket) do
    socket.assigns.current_scope
    |> Companies.turn_on(id)
    |> finish(socket, &"#{&1.name} can sign in again.")
  end

  defp finish(result, socket, success) do
    case result do
      {:ok, record} -> {:noreply, socket |> put_flash(:info, success.(record)) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp message(:last_owner),
    do: "A company needs at least one owner. Make someone else an owner first."

  defp message(:yourself), do: "You cannot turn off your own account."
  defp message(:not_found), do: "That is no longer here. The list has been refreshed."
  defp message(_not_allowed), do: "Your role does not allow that."

  defp load(socket) do
    scope = socket.assigns.current_scope
    manages? = Roles.can_manage_staff?(scope.user.role)

    socket
    |> assign_online()
    |> assign(
      staff: Companies.list_staff(scope),
      manages?: manages?,
      invites?: manages?,
      invitations: if(manages?, do: Companies.list_open_invitations(scope), else: [])
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:team}>
      <.header>
        Team
        <:subtitle>{staff_count(@staff)}</:subtitle>
      </.header>

      <div class={["grid items-start gap-6", @invites? && "lg:grid-cols-[1fr_20rem]"]}>
        <div class="grid gap-6">
          <section class="panel" aria-labelledby="staff-title">
            <h2 id="staff-title">People</h2>
            <ul class="rows">
              <li :for={person <- @staff} id={"person-#{person.id}"}>
                <.person person={person} me={@current_scope.user} online={@online} />
              </li>
            </ul>
          </section>

          <section :if={@invitations != []} class="panel" aria-labelledby="invitations-title">
            <h2 id="invitations-title">Waiting to join</h2>
            <ul class="rows">
              <li :for={invitation <- @invitations} id={"invitation-#{invitation.id}"}>
                <div class="min-w-0">
                  <p class="font-bold break-words">{invitation.email}</p>
                  <p class="quiet">
                    Invited as {role_name(invitation.role)} by {invitation.invited_by.name}, until {date(
                      invitation.expires_at,
                      @current_scope.company
                    )}
                  </p>
                </div>
                <.button
                  :if={Roles.can_manage?(@current_scope.user.role, invitation.role)}
                  phx-click="cancel_invitation"
                  phx-value-id={invitation.id}
                  aria-label={"Cancel the invitation for #{invitation.email}"}
                >
                  Cancel
                </.button>
              </li>
            </ul>
          </section>
        </div>

        <section :if={@invites?} class="panel" aria-labelledby="invite-title">
          <h2 id="invite-title">Invite someone</h2>
          <div :if={@new_link} class="notice" role="status">
            <p>
              Send this link to <strong>{@new_link.email}</strong>. It works once, for 7 days, and will
              not be shown again.
            </p>
            <input
              id="new-link"
              class="field mt-2"
              readonly
              aria-label="Invitation link"
              value={@new_link.url}
            />
            <.button
              type="button"
              class="button mt-2"
              phx-click={JS.dispatch("wicketdesk:copy", to: "#new-link")}
            >
              Copy link
            </.button>
          </div>
          <.form for={@form} id="invite-form" phx-change="check" phx-submit="invite" class="stack">
            <.input
              field={@form[:email]}
              type="email"
              label="Email"
              autocomplete="off"
              phx-debounce="blur"
              required
            />
            <.input
              field={@form[:role]}
              type="select"
              label="Role"
              options={role_options(Roles.manageable(@current_scope.user.role))}
            />
            <.button variant="primary" phx-disable-with="Creating link">Create link</.button>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :person, :map, required: true
  attr :me, :map, required: true
  attr :online, :any, required: true

  defp person(assigns) do
    ~H"""
    <div class="min-w-0">
      <p class="font-bold break-words">
        {@person.name}
        <span :if={@person.id == @me.id} class="tag">You</span>
        <span :if={@person.deactivated_at} class="tag tag-off">Turned off</span>
        <span :if={MapSet.member?(@online, @person.id)} class="tag">Online</span>
        <span :if={not @person.accepting_chats and is_nil(@person.deactivated_at)} class="tag tag-off">
          No new chats
        </span>
      </p>
      <p class="quiet break-words">{@person.email}</p>
    </div>

    <div class="flex flex-wrap items-center gap-2">
      <form
        :if={Roles.can_change_roles?(@me.role) and is_nil(@person.deactivated_at)}
        id={"role-form-#{@person.id}"}
        phx-submit="change_role"
        class="flex gap-2"
      >
        <input type="hidden" name="user_id" value={@person.id} />
        <select name="role" class="field" aria-label={"Role for #{@person.name}"}>
          {Phoenix.HTML.Form.options_for_select(role_options(Roles.all()), @person.role)}
        </select>
        <.button aria-label={"Save the role for #{@person.name}"}>Save role</.button>
      </form>
      <span
        :if={not Roles.can_change_roles?(@me.role) or @person.deactivated_at}
        class="quiet capitalize"
      >
        {@person.role}
      </span>

      <%= if @person.id != @me.id and Roles.can_manage?(@me.role, @person.role) do %>
        <.button
          :if={is_nil(@person.deactivated_at)}
          phx-click="turn_off"
          phx-value-id={@person.id}
          data-confirm={"Turn off #{@person.name}'s account? They will be signed out at once."}
          aria-label={"Turn off #{@person.name}"}
        >
          Turn off
        </.button>
        <.button
          :if={@person.deactivated_at}
          phx-click="turn_on"
          phx-value-id={@person.id}
          aria-label={"Turn on #{@person.name}"}
        >
          Turn on
        </.button>
      <% end %>
    </div>
    """
  end

  defp role_options(roles), do: Enum.map(roles, &{&1 |> to_string() |> String.capitalize(), &1})

  defp role_name(:manager), do: "a manager"
  defp role_name(role), do: "an #{role}"

  defp staff_count(staff) do
    case Enum.count(staff, &is_nil(&1.deactivated_at)) do
      1 -> "1 person can sign in"
      count -> "#{count} people can sign in"
    end
  end

  defp date(time, company) do
    time |> DateTime.shift_zone!(company.time_zone) |> Calendar.strftime("%-d %B %Y")
  end
end
