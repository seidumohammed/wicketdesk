defmodule WicketdeskWeb.Auth do
  @moduledoc "Connects the browser's session cookie to a person and their company."
  use WicketdeskWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Wicketdesk.{Accounts, Presence, Token}
  alias Wicketdesk.Accounts.{Roles, Scope}
  alias Wicketdesk.Assignments.Router

  ## Signing in and out

  @doc "Starts a session and goes to `path`, or to the page first asked for."
  def sign_in(conn, user, path \\ nil) do
    path = path || get_session(conn, :return_to) || ~p"/inbox"
    token = Accounts.create_session(user)

    conn
    |> forget_old_session()
    |> put_session(:session_token, token)
    |> put_session(:live_socket_id, Accounts.live_socket_id(Token.fingerprint(token)))
    |> redirect(to: path)
  end

  def sign_out(conn) do
    if token = get_session(conn, :session_token) do
      Accounts.delete_session(token)
      Accounts.disconnect_live([Token.fingerprint(token)])
    end

    conn |> forget_old_session() |> redirect(to: ~p"/")
  end

  # A fresh session ID stops an attacker from planting one before sign-in.
  defp forget_old_session(conn) do
    delete_csrf_token()
    conn = conn |> configure_session(renew: true) |> clear_session()

    # Makes the next token now. Left to the next page, two tabs loading at once
    # would each make one, and the buttons in the first would be refused.
    get_csrf_token()
    conn
  end

  ## For ordinary pages

  @doc """
  Refuses forms sent by other websites, and explains instead of "Forbidden".

  People meet this check too: a page goes out of date when they sign out in
  another tab, go back, or press "Sign out" twice. Nothing is changed.
  """
  def refuse_forged_forms(conn, _opts) do
    protect_from_forgery(conn, [])
  rescue
    Plug.CSRFProtection.InvalidCSRFTokenError ->
      conn |> explain_old_page() |> redirect(to: ~p"/") |> halt()
  end

  # Already signed out, which is what they asked for.
  defp explain_old_page(%{path_info: ["sign-out"]} = conn) do
    if get_session(conn, :session_token), do: say_old_page(conn), else: conn
  end

  defp explain_old_page(conn), do: say_old_page(conn)

  defp say_old_page(conn),
    do: put_flash(conn, :error, "That page was out of date, so nothing was changed. Try again.")

  def fetch_current_scope(conn, _opts) do
    token = get_session(conn, :session_token)
    assign(conn, :current_scope, scope_for_token(token))
  end

  def redirect_if_signed_in(conn, _opts) do
    if conn.assigns.current_scope,
      do: conn |> redirect(to: ~p"/inbox") |> halt(),
      else: conn
  end

  def require_signed_in(%{assigns: %{current_scope: %Scope{}}} = conn, _opts), do: conn

  def require_signed_in(conn, _opts) do
    conn
    |> put_flash(:error, "Sign in to see that page.")
    |> remember_page()
    |> redirect(to: ~p"/sign-in")
    |> halt()
  end

  def require_reports(conn, _opts) do
    if Roles.can_see_reports?(conn.assigns.current_scope.user.role) do
      conn
    else
      conn
      |> put_flash(:error, "Only owners and managers can open that page.")
      |> redirect(to: ~p"/inbox")
      |> halt()
    end
  end

  def require_owner(conn, _opts) do
    if Roles.can_manage_data?(conn.assigns.current_scope.user.role) do
      conn
    else
      conn
      |> put_flash(:error, "Only owners can open that page.")
      |> redirect(to: ~p"/inbox")
      |> halt()
    end
  end

  defp remember_page(%{method: "GET"} = conn),
    do: put_session(conn, :return_to, current_path(conn))

  defp remember_page(conn), do: conn

  ## For live pages

  @doc """
  Checks run each time a live page opens or reconnects.

  `:signed_in` lets in any member of staff. `:edits_company` and
  `:sees_reports` let in owners and managers only.
  """
  def on_mount(:signed_in, _params, session, socket) do
    socket =
      Phoenix.Component.assign_new(socket, :current_scope, fn ->
        scope_for_token(session["session_token"])
      end)

    if scope = socket.assigns.current_scope do
      if Phoenix.LiveView.connected?(socket) do
        :ok = Presence.join(self(), scope.user)
        # This also starts the company's router after a restart.
        Router.notify(scope.company.id)
      end

      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Sign in to see that page.")
       |> Phoenix.LiveView.redirect(to: ~p"/sign-in")}
    end
  end

  def on_mount(:edits_company, _params, _session, socket),
    do: let_in(socket, &Roles.can_edit_company?/1)

  def on_mount(:sees_reports, _params, _session, socket),
    do: let_in(socket, &Roles.can_see_reports?/1)

  defp let_in(socket, allowed?) do
    if allowed?.(socket.assigns.current_scope.user.role) do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Only owners and managers can open that page.")
       |> Phoenix.LiveView.redirect(to: ~p"/inbox")}
    end
  end

  defp scope_for_token(nil), do: nil

  defp scope_for_token(token),
    do: token |> Accounts.get_user_by_session_token() |> Scope.for_user()
end
