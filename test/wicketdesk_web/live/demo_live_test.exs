defmodule WicketdeskWeb.DemoLiveTest do
  use WicketdeskWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Wicketdesk.Companies.Company
  alias Wicketdesk.{Demo, Repo}

  setup %{conn: conn} do
    conn = post(conn, ~p"/demo")
    assert redirected_to(conn) == ~p"/demo"
    %{demo: conn}
  end

  test "a visitor gets the shop and the inbox with one click", %{demo: demo} do
    {:ok, view, html} = live(demo, ~p"/demo")
    assert html =~ ~s(src="/demo/shop")

    assert demo |> get(~p"/demo/shop") |> html_response(200) =~ "widget.js"
    assert demo |> get(~p"/inbox") |> html_response(200) =~ "Mina"

    assert view |> element("button", "Add a made-up customer") |> render_click() =~ "has written"
    assert view |> element("button", "Inbox") |> render_click() =~ "demo-shows-inbox"
  end

  test "demo pages may be framed by this site only", %{demo: demo} do
    [policy] = demo |> get(~p"/inbox") |> get_resp_header("content-security-policy")
    assert policy =~ "frame-ancestors 'self'"
  end

  test "real accounts have no demo pages", %{conn: conn} do
    conn = sign_in(conn, owner_fixture())
    assert conn |> get(~p"/demo") |> redirected_to() == ~p"/inbox"
    assert conn |> get(~p"/demo/shop") |> redirected_to() == ~p"/inbox"
  end

  test "ending the demo deletes it", %{demo: demo} do
    [company] = Demo.list()
    assert demo |> delete(~p"/sign-out") |> redirected_to() == ~p"/"
    refute Repo.get(Company, company.id)
    # The old address explains itself rather than asking for a password.
    assert demo |> get(~p"/demo") |> redirected_to() == ~p"/"
  end

  test "when time is up, the open page goes back to the start", %{demo: demo} do
    {:ok, view, _html} = live(demo, ~p"/demo")
    [company] = Demo.list()
    Demo.remove(company.id)
    flash = assert_redirect(view, ~p"/")
    assert flash["info"] =~ "has ended"
  end

  test "invitations and passwords are turned off", %{demo: demo} do
    {:ok, view, _html} = live(demo, ~p"/team")
    refute has_element?(view, "#invite-form")
    assert demo |> get(~p"/account") |> html_response(200) =~ "It has no password"
  end
end
