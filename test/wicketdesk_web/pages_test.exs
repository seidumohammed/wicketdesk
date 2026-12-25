defmodule WicketdeskWeb.PagesTest do
  use WicketdeskWeb.ConnCase, async: true

  alias Wicketdesk.{Accounts, Companies}

  test "registering creates a company and signs the owner in", %{conn: conn} do
    conn =
      post(conn, ~p"/register", %{
        "company" => %{"name" => "Fern House"},
        "owner" => %{"name" => "Ada", "email" => unique_email(), "password" => valid_password()}
      })

    assert redirected_to(conn) == ~p"/inbox"
    assert conn |> get(~p"/team") |> html_response(200) =~ "Fern House"
  end

  test "registering shows mistakes in both halves, and never the password", %{conn: conn} do
    html =
      conn
      |> post(~p"/register", %{
        "company" => %{"name" => ""},
        "owner" => %{"name" => "Ada", "email" => "nope", "password" => "hunter2"}
      })
      |> html_response(200)

    assert html =~ "Company name can&#39;t be blank."
    assert html =~ "Email must have the @ sign and no spaces."
    refute html =~ "hunter2"
  end

  test "registering with an address in use is refused", %{conn: conn} do
    owner = owner_fixture()

    html =
      conn
      |> post(~p"/register", %{
        "company" => %{"name" => "Copy"},
        "owner" => %{"name" => "A", "email" => owner.email, "password" => valid_password()}
      })
      |> html_response(200)

    assert html =~ "Email already has an account."
  end

  test "forms with missing or odd parts do not crash", %{conn: conn} do
    assert conn |> post(~p"/register", %{}) |> html_response(200)
    assert conn |> post(~p"/register", %{"owner" => "text"}) |> html_response(200)
    assert conn |> post(~p"/sign-in", %{}) |> html_response(200)
    assert conn |> post(~p"/sign-in", %{"user" => %{"email" => ["a"]}}) |> html_response(200)
    assert conn |> post(~p"/join", %{}) |> html_response(404)
    assert conn |> get(~p"/join?token[]=a") |> html_response(404)
  end

  test "signing in goes to the page first asked for", %{conn: conn} do
    owner = owner_fixture()
    conn = get(conn, ~p"/company")
    assert redirected_to(conn) == ~p"/sign-in"

    conn =
      post(conn, ~p"/sign-in", %{
        "user" => %{"email" => owner.email, "password" => valid_password()}
      })

    assert redirected_to(conn) == ~p"/company"
  end

  test "a wrong password says nothing about the account", %{conn: conn} do
    owner = owner_fixture()

    for email <- [owner.email, "nobody@example.test"] do
      html =
        conn
        |> post(~p"/sign-in", %{"user" => %{"email" => email, "password" => "wrong wrong wrong"}})
        |> html_response(200)

      assert html =~ "The email or password is not right."
    end
  end

  test "signing out ends the session in the database too", %{conn: conn} do
    conn = sign_in(conn, owner_fixture())
    token = get_session(conn, :session_token)

    assert conn |> delete(~p"/sign-out") |> redirected_to() == ~p"/"
    refute Accounts.get_user_by_session_token(token)
  end

  test "staff pages need a sign-in", %{conn: conn} do
    for path <- [~p"/inbox", ~p"/team", ~p"/company", ~p"/account"] do
      assert conn |> get(path) |> redirected_to() == ~p"/sign-in"
    end
  end

  test "changing a password signs other browsers out and keeps this one", %{conn: conn} do
    owner = owner_fixture()
    other_browser = Accounts.create_session(owner)
    conn = sign_in(conn, owner)

    conn =
      put(conn, ~p"/account", %{
        "user" => %{"current_password" => valid_password(), "password" => "another long one"}
      })

    refute Accounts.get_user_by_session_token(other_browser)
    assert conn |> get(~p"/team") |> html_response(200)
  end

  test "joining from a link", %{conn: conn} do
    owner = owner_fixture(company: "Fern House")
    {:ok, {invitation, token}} = Companies.invite(scope(owner), %{"email" => unique_email()})

    html = conn |> get(~p"/join?#{[token: token]}") |> html_response(200)
    assert html =~ "Join Fern House"
    assert html =~ invitation.email

    conn =
      post(conn, ~p"/join", %{
        "token" => token,
        "user" => %{"name" => "Bo", "password" => valid_password()}
      })

    assert redirected_to(conn) == ~p"/inbox"
    assert build_conn() |> get(~p"/join?#{[token: token]}") |> html_response(404)
  end

  test "pages cannot be framed and load only our own files", %{conn: conn} do
    [policy] = conn |> get(~p"/") |> get_resp_header("content-security-policy")
    assert policy =~ "default-src 'self'"
    assert policy =~ "frame-ancestors 'none'"
  end

  test "link tokens and passwords are hidden in the logs" do
    hidden = Phoenix.Logger.filter_values(%{"token" => "abc", "user" => %{"password" => "p"}})
    assert hidden == %{"token" => "[FILTERED]", "user" => %{"password" => "[FILTERED]"}}
  end
end
