defmodule WicketdeskWeb.RegistrationHTML do
  use WicketdeskWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="Create a company">
      <:intro>You become its first owner. Your team can join by private link.</:intro>
      <.form for={%{}} as={:registration} action={~p"/register"} class="stack">
        <.input field={@company[:name]} label="Company name" autocomplete="organization" required />
        <.input field={@owner[:name]} label="Your name" autocomplete="name" required />
        <.input field={@owner[:email]} type="email" label="Email" autocomplete="username" required />
        <.input
          field={@owner[:password]}
          type="password"
          label="Password"
          hint="At least 12 characters."
          autocomplete="new-password"
          required
        />
        <.button variant="primary">Create company</.button>
      </.form>
      <:footer>Already have an account? <.link href={~p"/sign-in"}>Sign in</.link></:footer>
    </Layouts.narrow>
    """
  end
end
