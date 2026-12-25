defmodule WicketdeskWeb.StaffPagesTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Wicketdesk.Companies

  setup do
    owner = owner_fixture(company: "Fern House")
    %{owner: owner, agent: staff_fixture(owner.company, :agent, name: "Ari Agent")}
  end

  test "each company sees only its own team", %{conn: conn, owner: owner} do
    other = owner_fixture(company: "Other House", name: "Zed Other")

    {:ok, _view, html} = conn |> sign_in(owner) |> live(~p"/team")
    assert html =~ "Ari Agent"
    refute html =~ "Zed Other"

    {:ok, _view, html} = conn |> sign_in(other) |> live(~p"/team")
    assert html =~ "Zed Other"
    refute html =~ "Ari Agent"
  end

  test "a forged request about another company's person changes nothing", ctx do
    other = owner_fixture(company: "Other House")
    {:ok, view, _html} = ctx.conn |> sign_in(other) |> live(~p"/team")

    assert render_click(view, "turn_off", %{"id" => ctx.agent.id}) =~ "That is no longer here."
    assert Wicketdesk.Repo.reload!(ctx.agent).deactivated_at == nil
  end

  test "an agent sees no controls, and a forged click is refused", ctx do
    {:ok, view, html} = ctx.conn |> sign_in(ctx.agent) |> live(~p"/team")
    refute html =~ "Turn off"
    refute html =~ "Invite someone"

    assert render_click(view, "turn_off", %{"id" => ctx.owner.id}) =~
             "Your role does not allow that."
  end

  test "agents cannot open the company page", ctx do
    assert {:error, {:redirect, %{to: "/inbox"}}} =
             ctx.conn |> sign_in(ctx.agent) |> live(~p"/company")
  end

  test "inviting shows the link once", ctx do
    {:ok, view, _html} = ctx.conn |> sign_in(ctx.owner) |> live(~p"/team")

    view
    |> form("#invite-form", invitation: %{email: "new@example.test", role: "agent"})
    |> render_submit()

    assert has_element?(view, "#new-link[value*='/join?token=']")
    assert render(view) =~ "Waiting to join"

    {:ok, _view, html} = ctx.conn |> sign_in(ctx.owner) |> live(~p"/team")
    assert html =~ "new@example.test"
    refute html =~ "/join?token="
  end

  test "agents do not see who has been invited", ctx do
    {:ok, _} = Companies.invite(scope(ctx.owner), %{"email" => "new@example.test"})
    {:ok, _view, html} = ctx.conn |> sign_in(ctx.agent) |> live(~p"/team")
    refute html =~ "new@example.test"
  end

  test "another person's change appears without a reload", ctx do
    {:ok, view, _html} = ctx.conn |> sign_in(ctx.owner) |> live(~p"/team")

    {:ok, {_, token}} = Companies.invite(scope(ctx.owner), %{"email" => unique_email()})

    {:ok, _} =
      Companies.accept_invitation(token, %{"name" => "Nia New", "password" => valid_password()})

    assert render(view) =~ "Nia New"
  end

  test "turning someone off tells their open pages to disconnect", ctx do
    conn = sign_in(ctx.conn, ctx.agent)
    WicketdeskWeb.Endpoint.subscribe(Plug.Conn.get_session(conn, :live_socket_id))

    {:ok, _} = Companies.turn_off(scope(ctx.owner), ctx.agent.id)

    assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, ~p"/team")
  end

  test "saving company details", ctx do
    {:ok, view, _html} = ctx.conn |> sign_in(ctx.owner) |> live(~p"/company")

    html =
      view
      |> form("#company-form", company: %{name: "Fern Hall", time_zone: "Africa/Accra"})
      |> render_submit()

    assert html =~ "Company details saved."

    assert %{name: "Fern Hall", time_zone: "Africa/Accra"} =
             Companies.get_company(scope(ctx.owner))
  end
end
