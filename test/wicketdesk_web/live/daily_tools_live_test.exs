defmodule WicketdeskWeb.DailyToolsLiveTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Chats, Companies}

  setup %{conn: conn} do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent, %{name: "Ari Agent"})
    customer = customer_fixture(owner.company)
    chat = taken_chat_fixture(customer, scope(agent), "Where is my order?")

    %{
      owner: owner,
      agent: agent,
      customer: customer,
      chat: chat,
      conn: sign_in(conn, agent),
      owner_conn: sign_in(build_conn(), owner)
    }
  end

  defp open(conn, chat) do
    {:ok, view, _html} = live(conn, ~p"/inbox/#{chat}")
    view
  end

  test "a private note appears for colleagues and is marked", ctx do
    colleague = open(ctx.owner_conn, ctx.chat)
    view = open(ctx.conn, ctx.chat)
    assert has_element?(view, "#note-form-#{ctx.chat.id}[hidden]")
    view |> element("#mode-note") |> render_click()
    assert has_element?(view, "#reply-form-#{ctx.chat.id}[hidden]")

    view
    |> form("#note-form-#{ctx.chat.id}", note: %{body: "Third time they ask"})
    |> render_submit()

    for page <- [view, colleague],
        do: assert(has_element?(page, ".private-note", "Third time they ask"))

    assert has_element?(view, ".private-note", "Only your team can see this")
    assert length(Chats.customer_messages(ctx.customer, 0)) == 1
  end

  test "a reply and a note keep separate drafts", ctx do
    view = open(ctx.conn, ctx.chat)
    view |> form("#reply-form-#{ctx.chat.id}", reply: %{body: "Dear Rae"}) |> render_change()
    view |> element("#mode-note") |> render_click()
    view |> form("#note-form-#{ctx.chat.id}", note: %{body: "Rude"}) |> render_change()
    assert has_element?(view, "#reply-body-#{ctx.chat.id}", "Dear Rae")
    refute has_element?(view, "#reply-body-#{ctx.chat.id}", "Rude")

    # After a reload the browser hands the note back, and it is shown as one.
    view = open(ctx.conn, ctx.chat)
    saved = %{client_id: Ecto.UUID.generate(), body: "Rude"}
    render_hook(view, "recover_draft", %{note: saved})
    assert has_element?(view, "#mode-note[aria-pressed=true]")
    assert has_element?(view, "#note-body-#{ctx.chat.id}", "Rude")
  end

  test "tags, contact and history are shown beside the chat", ctx do
    attrs = Map.put(text("Hello?"), :customer_contact, "rae@mail.example")
    {:ok, _} = Chats.send_from_customer(ctx.customer, attrs)
    view = open(ctx.conn, ctx.chat)
    assert has_element?(view, "#contact", "rae@mail.example")
    assert has_element?(view, "#history", "Taken by Ari")

    view |> form("#tag-form", tag: "Delivery") |> render_submit()
    assert has_element?(view, "#tags", "delivery")
    assert has_element?(view, "#chat-#{ctx.chat.id} .tag", "delivery")
    view |> element("#tags button") |> render_click()
    refute has_element?(view, "#tags")
  end

  test "passing a chat on to a colleague who is online", ctx do
    view = open(ctx.conn, ctx.chat)
    refute has_element?(view, "#pass-form")
    colleague = open(ctx.owner_conn, ctx.chat)
    assert has_element?(view, "#pass-to", "Olive Owner (0/4)")
    taken_chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner))
    assert has_element?(view, "#pass-to", "Olive Owner (1/4)")

    view
    |> form("#pass-form", pass: %{to: ctx.owner.id, note: "Needs a refund"})
    |> render_submit()

    assert has_element?(view, "#chat-holder", "Olive has this chat")
    refute has_element?(view, "#pass-form")
    assert has_element?(colleague, "#chat-holder", "You have this chat")
    assert has_element?(colleague, ".private-note", "Needs a refund")
    assert has_element?(colleague, "#history", "Passed to Olive by Ari")
  end

  test "a saved reply goes into the box with the customer's name", ctx do
    {:ok, page, _html} = live(ctx.owner_conn, ~p"/company/replies")

    page
    |> form("#saved-reply-form-new", saved_reply: %{name: "Hello", body: "Hi {name}!"})
    |> render_submit()

    assert has_element?(page, "#replies", "Hi {name}!")

    view = open(ctx.conn, ctx.chat)
    view |> element(".saved-replies button", "Hello") |> render_click()
    id = "reply-body-#{ctx.chat.id}"
    assert_push_event(view, "insert_text", %{id: ^id, text: "Hi Rae!"})

    assert {:error, {:redirect, _}} = live(ctx.conn, ~p"/company/replies")
  end

  test "search shows matches as text and opens the chat", ctx do
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("<b>order</b> 55"))
    {:ok, view, _html} = live(ctx.conn, ~p"/search")
    view |> form("#search-form", q: "order") |> render_change()
    assert_patch(view, ~p"/search?q=order")
    assert has_element?(view, "#found", "1 chat was found.")
    assert has_element?(view, "#results mark", "order")
    refute has_element?(view, "#results b")

    {:ok, _} = Chats.send_from_customer(ctx.customer, text("2 < 3, order?"))
    {:ok, _view, html} = live(ctx.conn, ~p"/search?q=order")
    assert html =~ ~r|2 &lt; 3, <mark[^>]*>order</mark>\?|

    {:ok, view, _html} = live(ctx.conn, ~p"/search?#{[q: "zebra"]}")
    assert has_element?(view, "#found", "Nothing was found.")
  end

  test "opening hours are saved, and mistakes are kept in the form", ctx do
    {:ok, page, _html} = live(ctx.owner_conn, ~p"/company")
    page |> form("#hours-form", hours: %{limited: "true"}) |> render_change()

    wrong = %{"1" => %{"open" => "true", "from" => "17:00", "to" => "09:00"}}
    html = page |> form("#hours-form", hours: %{limited: "true", days: wrong}) |> render_submit()
    assert html =~ "Monday must close after it opens."
    assert html =~ ~s(value="17:00")

    right = %{"1" => %{"open" => "true", "from" => "08:00", "to" => "09:00"}}
    page |> form("#hours-form", hours: %{limited: "true", days: right}) |> render_submit()
    assert %{hours: %{"1" => ["08:00", "09:00"]}} = Companies.get_company(scope(ctx.owner))
  end

  test "the inbox says when the company is closed", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")
    refute has_element?(view, "#closed-now")

    day = Date.utc_today() |> Date.add(2) |> Date.day_of_week()
    days = %{to_string(day) => %{"open" => "true", "from" => "10:00", "to" => "11:00"}}
    {:ok, _} = Companies.update_hours(scope(ctx.owner), %{"limited" => "true", "days" => days})
    assert has_element?(view, "#closed-now", "10:00")
  end
end
