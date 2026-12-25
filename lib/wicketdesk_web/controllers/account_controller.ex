defmodule WicketdeskWeb.AccountController do
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Accounts, Limits}
  alias WicketdeskWeb.Auth

  def edit(conn, _params) do
    show(conn, Accounts.change_password(conn.assigns.current_scope.user))
  end

  def update(conn, params) do
    attrs = if is_map(params["user"]), do: params["user"], else: %{}
    current = if is_binary(attrs["current_password"]), do: attrs["current_password"]

    user = conn.assigns.current_scope.user

    with :ok <- Limits.hit(:password, user.id),
         {:ok, {user, ended_sessions}} <- Accounts.update_password(user, current, attrs) do
      Accounts.disconnect_live(ended_sessions)

      conn
      |> put_flash(:info, "Password changed. Other browsers have been signed out.")
      |> Auth.sign_in(user)
    else
      {:error, {:too_many, seconds}} ->
        conn
        |> put_flash(:error, "Too many tries. Wait #{Limits.in_words(seconds)}, then try again.")
        |> redirect(to: ~p"/account")

      {:error, changeset} ->
        show(conn, %{changeset | action: :update})
    end
  end

  defp show(conn, changeset) do
    conn
    |> assign(:page_title, "Your account")
    |> render(:edit, form: Phoenix.Component.to_form(changeset, as: "user"))
  end
end
