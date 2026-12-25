defmodule WicketdeskWeb.InvitationController do
  @moduledoc """
  Joining a company from a private link.

  The token is a query parameter, not part of the path, because Phoenix hides
  the `token` parameter in its logs but writes the path in full.
  """
  use WicketdeskWeb, :controller

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Companies
  alias WicketdeskWeb.Auth

  def show(conn, params) do
    with_invitation(conn, params["token"], fn invitation ->
      form(
        conn,
        invitation,
        params["token"],
        User.registration_changeset(%User{}, %{}, hash_password: false)
      )
    end)
  end

  def accept(conn, %{"token" => token, "user" => %{} = attrs}) when is_binary(token) do
    case Companies.accept_invitation(token, Map.take(attrs, ["name", "password"])) do
      {:ok, user} ->
        conn |> put_flash(:info, "You have joined the team.") |> Auth.sign_in(user)

      {:error, :not_found} ->
        gone(conn)

      {:error, %Ecto.Changeset{} = changeset} ->
        with_invitation(conn, token, &form(conn, &1, token, changeset))
    end
  end

  def accept(conn, _params), do: gone(conn)

  defp with_invitation(conn, token, fun) do
    case Companies.get_invitation_by_token(token) do
      nil -> gone(conn)
      invitation -> fun.(invitation)
    end
  end

  defp form(conn, invitation, token, changeset) do
    conn
    |> assign(:page_title, "Join #{invitation.company.name}")
    |> render(:show,
      invitation: invitation,
      token: token,
      form: Phoenix.Component.to_form(changeset, as: "user")
    )
  end

  defp gone(conn) do
    conn |> put_status(:not_found) |> assign(:page_title, "Link not found") |> render(:gone)
  end
end
