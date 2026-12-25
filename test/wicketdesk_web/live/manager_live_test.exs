defmodule WicketdeskWeb.ManagerLiveTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Assignments, Chats, Companies}

  setup %{conn: conn} do
    owner = owner_fixture()
    %{conn: sign_in(conn, owner), owner: owner, staff: scope(owner)}
  end

  test "agents are sent away from every page and from the download", ctx do
    conn = sign_in(build_conn(), staff_fixture(ctx.owner.company, :agent))

    for path <- ["/reports", "/reports/now", "/reports/activity"],
        do: assert({:error, {:redirect, %{to: "/inbox"}}} = live(conn, path))

    assert conn |> get(~p"/reports/chats.csv") |> redirected_to() == "/inbox"
    assert build_conn() |> get(~p"/reports/chats.csv") |> redirected_to() == "/sign-in"

    {:ok, inbox, _} = live(conn, ~p"/inbox")
    refute has_element?(inbox, "nav a", "Reports")
  end

  test "the live view follows the queue by itself", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/reports/now")
    assert view |> element("#now-queued") |> render() =~ ">0<"

    chat = chat_fixture(customer_fixture(ctx.owner.company), ctx.staff, "Hello", "Waiting Wil")
    send(view.pid, :read_again)
    assert view |> element("#now-queue") |> render() =~ "Waiting Wil"

    {:ok, _} = Assignments.take(ctx.staff, chat)
    send(view.pid, :read_again)
    refute has_element?(view, "#now-queue")
    assert view |> element("#now-person-#{ctx.owner.id}") |> render() =~ "1/"
  end

  test "news makes the live view read again without a push from the test", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/reports/now")
    chat_fixture(customer_fixture(ctx.owner.company), ctx.staff, "Hello", "Waiting Wil")
    Process.sleep(1_200)
    assert has_element?(view, "#now-queue", "Waiting Wil")
  end

  test "figures, comments and dates", ctx do
    customer = customer_fixture(ctx.owner.company)
    chat = taken_chat_fixture(customer, ctx.staff)
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Hi"))
    {:ok, chat} = Assignments.close(ctx.staff, chat)
    {:ok, _} = Chats.rate(customer, chat.version, %{good: true, comment: "<b>Kind</b>"})

    {:ok, view, html} = live(ctx.conn, ~p"/reports")
    assert html =~ "&lt;b&gt;Kind&lt;/b&gt;"
    assert view |> element("#rated") |> render() =~ "1 of 1"

    view |> form("#period-form", from: "2026-01-01", to: "2026-01-31") |> render_submit()
    assert_patch(view, "/reports?from=2026-01-01&to=2026-01-31")
    assert view |> element("#visits") |> render() =~ ">0<"

    # A year is shown in weeks.
    assert ctx.conn |> live(~p"/reports?from=2025-01-01&to=2025-12-31") |> elem(2) =~ "by week"
  end

  test "the file has the visits, no message text, and is in the log", ctx do
    customer = customer_fixture(ctx.owner.company)

    {:ok, message} =
      Chats.send_from_customer(
        customer,
        text("a secret question", %{customer_name: "=Rae", customer_contact: "rae@example.test"})
      )

    {:ok, chat} = Chats.get_chat(ctx.staff, message.chat_id)
    {:ok, _} = Assignments.take(ctx.staff, chat)

    conn = get(ctx.conn, ~p"/reports/chats.csv")
    body = response(conn, 200)
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ ~r/attachment; filename="chats-[\d-]+-to-[\d-]+\.csv"/
    assert body =~ "#{chat.id},'=Rae,"
    refute body =~ "secret"
    refute body =~ "rae@example.test"

    assert {:ok, view, _} = live(ctx.conn, ~p"/reports/activity")
    assert has_element?(view, "#activity li", "downloaded chats")
    assert has_element?(view, "#activity li", "=Rae")
  end

  test "every kind of entry in the log can be shown", ctx do
    agent = staff_fixture(ctx.owner.company, :agent, %{name: "Ash Agent"})

    for kind <- Ecto.Enum.values(Wicketdesk.Activity.Action, :kind),
        do: Wicketdesk.Activity.record!(ctx.owner, kind, target_id: agent.id, detail: "detail")

    chat = chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)

    for {kind, n} <- Enum.with_index(Ecto.Enum.values(Wicketdesk.Chats.Event, :kind)) do
      Wicketdesk.Repo.insert!(%Wicketdesk.Chats.Event{
        company_id: chat.company_id,
        chat_id: chat.id,
        version: 10 + n,
        kind: kind,
        agent_id: agent.id,
        by_id: ctx.owner.id
      })
    end

    {:ok, view, html} = live(ctx.conn, ~p"/reports/activity")
    assert html =~ "Ash Agent took"

    view |> form("#person-form", person: agent.id) |> render_change()
    assert_patch(view, "/reports/activity?person=#{agent.id}")
    assert {:ok, _, _} = live(ctx.conn, ~p"/reports/activity?person=x&before=x")
  end

  test "staff see a rating on the chat as soon as it is given", ctx do
    customer = customer_fixture(ctx.owner.company)
    {:ok, chat} = Assignments.close(ctx.staff, taken_chat_fixture(customer, ctx.staff))
    {:ok, view, _} = live(ctx.conn, ~p"/inbox/#{chat}")
    refute has_element?(view, ".rated")

    {:ok, _} = Chats.rate(customer, chat.version, %{good: false, comment: "Slow"})
    assert view |> element(".rated") |> render() =~ "not good"
    assert has_element?(view, ".rated", "Slow")
  end

  test "a manager who becomes an agent loses the pages at once", ctx do
    manager = staff_fixture(ctx.owner.company, :manager)
    conn = sign_in(build_conn(), manager)
    {:ok, _, _} = live(conn, ~p"/reports")
    {:ok, _} = Companies.change_role(ctx.staff, manager.id, "agent")
    assert {:error, {:redirect, %{to: "/inbox"}}} = live(conn, ~p"/reports")
  end
end
