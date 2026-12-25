defmodule WicketdeskWeb.PasswordResetHTML do
  use WicketdeskWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="Forgot your password?" panel={@on?}>
      <:intro :if={@on?}>We will email you a link to choose a new one.</:intro>
      <:intro :if={not @on?}>
        This server cannot send email yet, so it cannot give you a new password. Another owner or
        manager on your team can turn your account off and invite you again with a different email address.
      </:intro>
      <.form :if={@on?} for={@form} action={~p"/forgot-password"} class="stack">
        <.input field={@form[:email]} type="email" label="Email" autocomplete="username" required />
        <.button variant="primary">Email me a link</.button>
      </.form>
      <:footer><.link href={~p"/sign-in"}>Back to sign in</.link></:footer>
    </Layouts.narrow>
    """
  end

  def sent(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="Check your email" panel={false}>
      <:intro>
        If that address has an account, a link is on its way. It works once, for one hour. Look in
        your spam folder too.
      </:intro>
      <:footer><.link href={~p"/sign-in"}>Back to sign in</.link></:footer>
    </Layouts.narrow>
    """
  end

  def edit(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="Choose a new password">
      <:intro>For <strong>{@user.email}</strong>. Every browser will be signed out.</:intro>
      <.form for={@form} action={~p"/new-password"} method="post" class="stack">
        <input type="hidden" name="token" value={@token} />
        <input type="hidden" name="username" autocomplete="username" value={@user.email} />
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
    </Layouts.narrow>
    """
  end

  def gone(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="This link does not work" panel={false}>
      <:intro>It may have been used, or it is more than an hour old.</:intro>
      <:footer><.link href={~p"/forgot-password"}>Ask for a new link</.link></:footer>
    </Layouts.narrow>
    """
  end
end
