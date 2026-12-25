defmodule WicketdeskWeb.AccountHTML do
  use WicketdeskWeb, :html

  def edit(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:account}>
      <.header>
        Your account
        <:subtitle>{@current_scope.user.name}, {@current_scope.user.email}</:subtitle>
      </.header>
      <section :if={Wicketdesk.Demo.demo?(@current_scope.company)} class="panel max-w-md">
        <p>This is a demo account. It has no password.</p>
      </section>
      <section :if={not Wicketdesk.Demo.demo?(@current_scope.company)} class="panel max-w-md">
        <h2>Change password</h2>
        <.form for={@form} action={~p"/account"} method="put" class="stack">
          <input
            type="hidden"
            name="username"
            autocomplete="username"
            value={@current_scope.user.email}
          />
          <.input
            id="user_current_password"
            name="user[current_password]"
            type="password"
            label="Current password"
            value=""
            errors={for {:current_password, error} <- @form.errors, do: translate_error(error)}
            autocomplete="current-password"
            required
          />
          <.input
            field={@form[:password]}
            type="password"
            label="New password"
            hint="At least 12 characters."
            value=""
            autocomplete="new-password"
            required
          />
          <.button variant="primary">Change password</.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end
end
