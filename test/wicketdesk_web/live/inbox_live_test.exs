defmodule WicketdeskWeb.InboxLiveTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Message

  setup %{conn: conn} do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent, name: "Ari Agent")
    customer = customer_fixture(owner.company)
    chat = chat_fixture(customer, scope(owner), "Where is my order?")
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
    assert_push_event(view, "reply_sent", %{})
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
    assert_push_event(view, "reply_sent", %{})
    refute draft_id(view, ctx.chat) == id

    # Even pressing Send with the old ID adds nothing.
    render_hook(view, "send", old)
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
