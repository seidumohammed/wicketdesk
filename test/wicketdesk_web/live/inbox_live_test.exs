defmodule WicketdeskWeb.InboxLiveTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Assignments
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Message
  alias Wicketdesk.Companies

  setup %{conn: conn} do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent, name: "Ari Agent")
    customer = customer_fixture(owner.company)
    chat = taken_chat_fixture(customer, scope(agent), "Where is my order?")
    %{owner: owner, agent: agent, customer: customer, chat: chat, conn: sign_in(conn, agent)}
  end

  defp form_id(chat), do: "#reply-form-#{chat.id}"

  defp reply(view, chat, body) do
    view |> form(form_id(chat), reply: %{body: body}) |> render_submit()
  end

  defp draft_id(view, chat) do
    [id] =
      view
      |> element("#{form_id(chat)} input[type=hidden]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("value")

    id
  end

  test "a new customer appears in the list without a reload", ctx do
    {:ok, view, html} = live(ctx.conn, ~p"/inbox")
    assert html =~ "1 customer is waiting for a reply"

    chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner), "Hello", "Newcomer")
    assert render(view) =~ "Newcomer"
    assert render(view) =~ "2 customers are waiting for a reply"
  end

  test "reading and answering", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    assert has_element?(view, ".from-customer", "Where is my order?")

    reply(view, ctx.chat, "On its way")
    assert has_element?(view, ".from-staff", "On its way")
    assert_push_event(view, "text_saved", %{})
    refute has_element?(view, ".tag-waiting")

    {:ok, _} = Chats.send_from_customer(ctx.customer, text("Thanks!"))
    assert has_element?(view, ".from-customer", "Thanks!")
    assert has_element?(view, ".tag-waiting")
  end

  test "text from a customer is never run as HTML", ctx do
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("<script>alert(1)</script>"))
    {:ok, _view, html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    assert html =~ "&lt;script&gt;alert(1)"
    refute html =~ "<script>alert(1)"
  end

  test "a missed update is noticed and filled in", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")

    # Saved without telling anyone, as if two updates were lost on the way.
    [second, third] =
      for {seq, body} <- [{2, "Second"}, {3, "Third"}] do
        Wicketdesk.Repo.insert!(%Message{
          company_id: ctx.chat.company_id,
          chat_id: ctx.chat.id,
          sender: :customer,
          seq: seq,
          client_id: Ecto.UUID.generate(),
          body: body
        })
      end

    # Only the later one is heard of. Both must appear, in order.
    send(view.pid, {:message, third})
    assert view |> render() |> texts() == ["Where is my order?", "Second", "Third"]

    # Repeats and old numbers change nothing.
    for message <- [third, second], do: send(view.pid, {:message, message})
    assert view |> render() |> count("from-customer") == 3
  end

  defp texts(html) do
    for bubble <- html |> LazyHTML.from_fragment() |> LazyHTML.query(".bubble"),
        do: LazyHTML.text(bubble)
  end

  defp count(html, class),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query("li.#{class}") |> Enum.count()

  test "a reply that was saved before the connection dropped is not offered again", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    id = draft_id(view, ctx.chat)
    reply(view, ctx.chat, "On its way")

    # The page opens again, and the browser hands back what was in the box.
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    old = %{"reply" => %{"client_id" => id, "body" => "On its way"}}
    render_hook(view, "recover_draft", old)
    assert_push_event(view, "text_saved", %{})
    refute draft_id(view, ctx.chat) == id

    # Even pressing Send with the old ID adds nothing.
    render_hook(view, "send_reply", old)
    assert view |> render() |> count("from-staff") == 1
  end

  test "a reply that was not saved comes back with its ID", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    id = Ecto.UUID.generate()
    render_hook(view, "recover_draft", %{"reply" => %{"client_id" => id, "body" => "Half wri"}})

    assert draft_id(view, ctx.chat) == id
    assert has_element?(view, "textarea", "Half wri")
  end

  test "each chat keeps its own unsent reply", ctx do
    other = chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner), "Hi", "Other")
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    view |> form(form_id(ctx.chat), reply: %{body: "Draft one"}) |> render_change()

    render_patch(view, ~p"/inbox/#{other}")
    refute has_element?(view, "textarea", "Draft one")
    refute has_element?(view, ".bubble", "Where is my order?")

    render_patch(view, ~p"/inbox/#{ctx.chat}")
    assert has_element?(view, "textarea", "Draft one")
  end

  test "messages for a chat that is no longer open are not shown", ctx do
    other = chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner), "Hi", "Other")
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    render_patch(view, ~p"/inbox/#{other}")

    {:ok, _} = Chats.send_from_customer(ctx.customer, text("Late one"))
    refute has_element?(view, ".bubble", "Late one")
  end

  test "typing shows on the other side, and colleagues see each other", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")

    Chats.typing(ctx.chat, :customer)
    assert has_element?(view, ".typing", "Rae is typing")

    Chats.typing(ctx.chat, {:staff, ctx.owner})
    assert has_element?(view, ".typing", "Olive Owner is also writing a reply")

    Chats.subscribe(ctx.chat)
    view |> form(form_id(ctx.chat), reply: %{body: "H"}) |> render_change()
    agent_id = ctx.agent.id
    assert_receive {:typing, {:staff, %{id: ^agent_id}}}
    refute has_element?(view, ".typing", "Ari")
  end

  test "earlier messages can be opened in a long chat", ctx do
    for i <- 2..(Chats.page_size() + 5) do
      {:ok, _} = Chats.send_from_customer(ctx.customer, text("Line #{i}"))
    end

    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    refute has_element?(view, ".bubble", "Where is my order?")

    html = view |> element("button", "Show earlier messages") |> render_click()
    assert count(html, "message") == Chats.page_size() + 5
    assert view |> element("ol.messages li:first-child .bubble") |> render() =~ "Where is my"
    refute has_element?(view, "button", "Show earlier messages")
  end

  test "the queue shows who waits, and taking moves the customer", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")
    refute has_element?(view, "#queue")

    waiting = chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner), "Hi", "Nia")
    assert has_element?(view, "#queued-#{waiting.id}", "Nia")

    view |> element("button", "Take the next one") |> render_click()
    assert_patch(view, ~p"/inbox/#{waiting}")
    refute has_element?(view, "#queue")
    assert has_element?(view, "#chat-holder", "You have this chat")
    assert has_element?(view, "#mine-title", "2/4")
    assert has_element?(view, ".news", "Nia is yours")

    view |> element("button", "Close chat") |> render_click()
    assert has_element?(view, "#chat-holder", "Closed")
    assert has_element?(view, "#mine-title", "1/4")
    assert has_element?(view, "#{form_id(waiting)}[hidden]")
  end

  test "losing a chat while typing keeps the text and sends nothing", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    view |> form(form_id(ctx.chat), reply: %{body: "Almost done"}) |> render_change()

    {:ok, _} = Assignments.take(scope(ctx.owner), ctx.chat)
    assert has_element?(view, "#chat-holder", "Olive")
    assert has_element?(view, "textarea", "Almost done")
    refute has_element?(view, "button", "Send")

    # Pressing Enter just before the page changed.
    assert reply(view, ctx.chat, "Almost done") =~ "Your text is still here."
    assert has_element?(view, "textarea", "Almost done")
    assert view |> render() |> count("from-staff") == 0
  end

  test "text that never reached the server comes back after a lost chat", ctx do
    {:ok, _} = Assignments.take(scope(ctx.owner), ctx.chat)
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    assert has_element?(view, "#{form_id(ctx.chat)}[hidden]")

    # What the browser does by itself when it is connected again.
    saved = %{client_id: Ecto.UUID.generate(), body: "Almost done"}
    render_hook(view, "recover_draft", %{reply: saved})
    assert has_element?(view, "textarea", "Almost done")
    refute has_element?(view, "#{form_id(ctx.chat)}[hidden]")
    refute has_element?(view, "button", "Send")
  end

  test "a colleague who disconnected is shown with the time left", ctx do
    {:ok, view, _html} = live(sign_in(build_conn(), ctx.owner), ~p"/inbox/#{ctx.chat}")
    assert has_element?(view, "#chat-holder", "Ari is offline")
    refute has_element?(view, ".moves-on")

    {:ok, _} = Assignments.share_out(ctx.owner.company_id, [ctx.owner.id])
    assert has_element?(view, ".moves-on", "Moves on in")

    {:ok, _} = Assignments.share_out(ctx.owner.company_id, [ctx.owner.id, ctx.agent.id])
    refute has_element?(view, ".moves-on")
  end

  test "old news about a chat does not undo newer news", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{ctx.chat}")
    {:ok, _} = Assignments.take(scope(ctx.owner), ctx.chat)
    send(view.pid, {:chat, ctx.chat})
    assert has_element?(view, "#chat-holder", "Olive")
  end

  test "someone with no room is told, and the limit follows the company", ctx do
    waiting = chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.owner), "Hi", "Nia")
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox/#{waiting}")

    {:ok, _} = Companies.update_company(scope(ctx.owner), %{"chat_limit" => "1"})
    assert has_element?(view, "#mine-title", "1/1")
    assert view |> element("button", "Take this chat") |> render_click() =~ "already have 1 chat."
  end

  test "the switch for new chats is saved", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")
    view |> element("#accepting") |> render_click()
    assert has_element?(view, "#accepting[aria-checked=false]")

    {:ok, view, _html} = live(ctx.conn, ~p"/inbox")
    assert has_element?(view, "#accepting[aria-checked=false]")
    {:ok, team, _html} = live(sign_in(build_conn(), ctx.owner), ~p"/team")
    assert render(team) =~ "No new chats"
    assert render(team) =~ "Online"
  end

  test "another company's chat is not found", ctx do
    conn = sign_in(build_conn(), owner_fixture())

    for id <- [ctx.chat.id, "abc", "99999999999999999999"] do
      assert {:error, {:live_redirect, %{to: "/inbox", flash: flash}}} =
               live(conn, "/inbox/#{id}")

      assert flash["error"] == "That chat was not found."
    end
  end

  test "the customer page opens without an account", ctx do
    html = build_conn() |> get(~p"/chat/#{ctx.owner.company.chat_key}") |> html_response(200)
    assert html =~ ctx.owner.company.name
    refute html =~ "Olive"

    assert build_conn() |> get(~p"/chat/#{Ecto.UUID.generate()}") |> html_response(404)
    assert build_conn() |> get("/chat/nonsense") |> html_response(404)
  end
end
