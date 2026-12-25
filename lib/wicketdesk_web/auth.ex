defmodule WicketdeskWeb.Auth do
  @moduledoc "Connects the browser's session cookie to a person and their company."
  use WicketdeskWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Wicketdesk.{Accounts, Demo, Token}
  alias Wicketdesk.Accounts.{Roles, Scope}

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
    conn |> configure_session(renew: true) |> clear_session()
  end

  defp home_for(scope), do: if(Demo.demo?(scope.company), do: ~p"/demo", else: ~p"/inbox")

  ## For ordinary pages

  def fetch_current_scope(conn, _opts) do
    token = get_session(conn, :session_token)
    assign(conn, :current_scope, scope_for_token(token))
  end

  def redirect_if_signed_in(conn, _opts) do
    if conn.assigns.current_scope,
      do: conn |> redirect(to: home_for(conn.assigns.current_scope)) |> halt(),
      else: conn
  end

  def require_signed_in(%{assigns: %{current_scope: %Scope{}}} = conn, _opts), do: conn

  def require_signed_in(conn, _opts) do
    if match?(["demo" | _], conn.path_info) do
      conn
      |> put_flash(:info, "That demo has ended. You can start another one.")
      |> redirect(to: ~p"/")
      |> halt()
    else
      conn
      |> put_flash(:error, "Sign in to see that page.")
      |> remember_page()
      |> redirect(to: ~p"/sign-in")
      |> halt()
    end
  end

  @doc """
  The demo shows the inbox and a shop side by side in frames, so its own pages
  may be framed by this site. Real accounts never can be.
  """
  def allow_demo_frames(%{assigns: %{current_scope: %Scope{company: company}}} = conn, _opts) do
    if Demo.demo?(company) do
      [policy] = get_resp_header(conn, "content-security-policy")
      policy = String.replace(policy, "frame-ancestors 'none'", "frame-ancestors 'self'")
      put_resp_header(conn, "content-security-policy", policy)
    else
      conn
    end
  end

  def allow_demo_frames(conn, _opts), do: conn

  defp remember_page(%{method: "GET"} = conn),
    do: put_session(conn, :return_to, current_path(conn))

  defp remember_page(conn), do: conn

  ## For live pages

  @doc """
  Checks run each time a live page opens or reconnects.

  `:signed_in` lets in any member of staff. `:edits_company` lets in owners
  and managers only. `:demo` lets in demo visitors only.
  """
  def on_mount(:signed_in, _params, session, socket) do
    socket =
      Phoenix.Component.assign_new(socket, :current_scope, fn ->
        scope_for_token(session["session_token"])
      end)

    if socket.assigns.current_scope do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Sign in to see that page.")
       |> Phoenix.LiveView.redirect(to: ~p"/sign-in")}
    end
  end

  def on_mount(:edits_company, _params, _session, socket) do
    if Roles.can_edit_company?(socket.assigns.current_scope.user.role) do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Only owners and managers can open that page.")
       |> Phoenix.LiveView.redirect(to: ~p"/inbox")}
    end
  end

  def on_mount(:demo, _params, _session, socket) do
    if Demo.demo?(socket.assigns.current_scope.company),
      do: {:cont, socket},
      else: {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/inbox")}
  end

  defp scope_for_token(nil), do: nil

  defp scope_for_token(token),
    do: token |> Accounts.get_user_by_session_token() |> Scope.for_user()
end
