defmodule WicketdeskWeb.SessionHTML do
  use WicketdeskWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="Sign in">
      <.form for={@form} action={~p"/sign-in"} class="stack">
        <.input field={@form[:email]} type="email" label="Email" autocomplete="username" required />
        <.input
          field={@form[:password]}
          type="password"
          label="Password"
          value=""
          autocomplete="current-password"
          required
        />
        <.button variant="primary">Sign in</.button>
      </.form>
      <:footer><.link href={~p"/forgot-password"}>Forgot your password?</.link></:footer>
      <:footer>New here? <.link href={~p"/register"}>Create a company</.link></:footer>
    </Layouts.narrow>
    """
  end
end
