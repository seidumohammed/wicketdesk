defmodule WicketdeskWeb.InboxRushTest do
  @moduledoc "Many changes at once, with the pause that the live inbox uses."
  use WicketdeskWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Assignments, Chats, Companies}

  setup %{conn: conn} do
    pause(100)
    on_exit(fn -> pause(0) end)
    owner = owner_fixture()
    %{owner: owner, conn: sign_in(conn, owner)}
  end

  defp pause(ms), do: Application.put_env(:wicketdesk, :inbox_pause_ms, ms)

  # After a rush the page must show the same as one that is opened now. Only
  # the notice about a new chat is left out, because a new page has none.
  defp lists(view) do
    page = view |> render() |> LazyHTML.from_fragment()

    for id <- ~w(#rail .chat-list),
        do: page |> LazyHTML.query(id) |> LazyHTML.text() |> String.replace("P0 is yours", "")
  end

  test "the page catches up with a rush of new chats, messages and moves", ctx do
    staff = scope(ctx.owner)
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")

    customers = for _ <- 1..60, do: customer_fixture(ctx.owner.company)

    [first | _] =
      chats = for {c, i} <- Enum.with_index(customers), do: chat_fixture(c, staff, "Hi", "P#{i}")

    # The first change is shown at once, and the rest wait.
    assert has_element?(view, "#queued-#{first.id}")
    refute has_element?(view, "#queued-#{List.last(chats).id}")

    {:ok, taken} = Assignments.take(staff, first)
    {:ok, _} = Chats.send_from_customer(hd(customers), text("Still there?"))
    {:ok, _} = Chats.delete(staff, Enum.at(chats, 1))
    Process.sleep(150)

    {:ok, fresh, _html} = live(ctx.conn, ~p"/inbox")
    assert lists(view) == lists(fresh)
    assert has_element?(view, "#chat-#{taken.id}", "Still there?")
    refute has_element?(view, "#queued-#{Enum.at(chats, 1).id}")
    assert has_element?(view, "#queue-more", "and 8 more")
    # The order of a long queue is by who came first.
    refute has_element?(view, "#queued-#{List.last(chats).id}")
  end

  test "a long list of colleagues' chats is cut", ctx do
    {:ok, _} = Companies.update_company(scope(ctx.owner), %{"chat_limit" => "20"})
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")

    for i <- 1..3 do
      agent = staff_fixture(ctx.owner.company, :agent, name: "Agent #{i}")
      for _ <- 1..18, do: taken_chat_fixture(customer_fixture(ctx.owner.company), scope(agent))
    end

    Process.sleep(150)
    assert has_element?(view, "#team-more", "and 4 more")
    assert has_element?(view, "#team-title")
  end

  test "older news does not undo what the person just did", ctx do
    staff = scope(ctx.owner)
    {:ok, _, _} = live(ctx.conn, ~p"/inbox")
    chat = chat_fixture(customer_fixture(ctx.owner.company), staff)
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{chat}")

    # Starts the pause. The next message then waits as news of the old state.
    chat_fixture(customer_fixture(ctx.owner.company), staff)
    render(view)
    send(view.pid, {:chat, chat})
    view |> element("button", "Take this chat") |> render_click()
    Process.sleep(150)
    assert has_element?(view, "#chat-holder", "You have this chat")
    view |> form("#reply-form-#{chat.id}", reply: %{body: "Hello"}) |> render_submit()
    assert has_element?(view, ".from-staff", "Hello")
  end
end
