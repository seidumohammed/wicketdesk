defmodule WicketdeskWeb.ConnCase do
  @moduledoc "For tests that open pages. Database changes are undone after each test."

  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint WicketdeskWeb.Endpoint

      use WicketdeskWeb, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import WicketdeskWeb.ConnCase
      import Wicketdesk.AccountsFixtures
    end
  end

  setup tags do
    Wicketdesk.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc "Signs in the way a browser does, through the session."
  def sign_in(conn, user) do
    token = Wicketdesk.Accounts.create_session(user)
    hash = Wicketdesk.Token.fingerprint(token)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:session_token, token)
    |> Plug.Conn.put_session(:live_socket_id, Wicketdesk.Accounts.live_socket_id(hash))
  end

  @doc """
  Where the forms on a page really send their text, as `{method, path}`.

  A test that posts by itself does not notice a form that goes elsewhere.
  """
  def form_targets(html) do
    page = LazyHTML.from_document(html)

    for form <- LazyHTML.query(page, "form[action]") do
      hidden = form |> LazyHTML.query("input[name=_method]") |> LazyHTML.attribute("value")
      [method] = hidden ++ (LazyHTML.attribute(form, "method") |> Enum.take(1 - length(hidden)))
      [action] = LazyHTML.attribute(form, "action")
      {String.upcase(method), URI.parse(action).path}
    end
  end
end
