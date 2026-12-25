defmodule WicketdeskWeb.InvitationHTML do
  use WicketdeskWeb, :html

  def show(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title={"Join #{@invitation.company.name}"}>
      <:intro>
        You were invited as {role_with_article(@invitation.role)}, using <strong>{@invitation.email}</strong>.
      </:intro>
      <p :if={@current_scope} class="notice">
        You are signed in as {@current_scope.user.email}. Joining will sign that account out here.
      </p>
      <.form for={@form} action={~p"/join"} class="stack">
        <input type="hidden" name="token" value={@token} />
        <.error :for={error <- @form[:email].errors}>
          This email address {translate_error(error)}.
        </.error>
        <.input field={@form[:name]} label="Your name" autocomplete="name" required />
        <.input
          field={@form[:password]}
          type="password"
          label="Choose a password"
          hint="At least 12 characters."
          autocomplete="new-password"
          required
        />
        <.button variant="primary">Join the team</.button>
      </.form>
    </Layouts.narrow>
    """
  end

  def gone(assigns) do
    ~H"""
    <Layouts.narrow flash={@flash} title="This link does not work" panel={false}>
      <:intro>
        It may have been used, cancelled or replaced, or it is more than 7 days old. Ask the person
        who invited you for a new one.
      </:intro>
      <:footer><.link href={~p"/sign-in"}>Go to sign in</.link></:footer>
    </Layouts.narrow>
    """
  end

  defp role_with_article(:agent), do: "an agent"
  defp role_with_article(:owner), do: "an owner"
  defp role_with_article(:manager), do: "a manager"
end
