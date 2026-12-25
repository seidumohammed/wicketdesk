defmodule WicketdeskWeb.CustomerChannelTest do
  use Wicketdesk.DataCase, async: true

  import Phoenix.ChannelTest
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Assignments
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Customer
  alias Wicketdesk.Token
  alias WicketdeskWeb.CustomerSocket

  @endpoint WicketdeskWeb.Endpoint

  setup do
    owner = owner_fixture(name: "Olive Owner")
    {token, hash} = Token.new()

    %{
      owner: owner,
      staff: scope(owner),
      token: token,
      customer: %Customer{company_id: owner.company_id, token_hash: hash}
    }
  end

  defp open(ctx, seq \\ 0, token \\ nil) do
    params = %{
      "key" => ctx.owner.company.chat_key,
      "token" => token || ctx.token,
      "after" => seq
    }

    CustomerSocket |> socket(nil, %{address: "test"}) |> subscribe_and_join("chat", params)
  end

  defp message(body), do: %{"id" => Ecto.UUID.generate(), "body" => body, "name" => "Rae"}

  test "a new customer starts with nothing, and their first message makes the chat", ctx do
    assert {:ok, %{messages: [], more: false}, socket} = open(ctx)
    assert Chats.list_chats(ctx.staff) == []

    ref = push(socket, "send", message("Hello"))
    assert_reply ref, :ok, %{message: %{seq: 1, body: "Hello"}}
    assert [%{customer_name: "Rae"}] = Chats.list_chats(ctx.staff)
  end

  test "replies arrive live with a first name and no other staff details", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, _, _socket} = open(ctx)
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Hi Rae"))

    assert_push "message", %{seq: 2, sender: :staff} = reply
    assert reply.name == "Olive"
    assert reply |> Map.keys() |> Enum.sort() == [:body, :name, :sender, :sent_at, :seq]
  end

  test "coming back brings only what was missed", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("While you were away"))

    assert {:ok, %{messages: [%{seq: 2, body: "While you were away"}]}, socket} = open(ctx, 1)

    ref = push(socket, "catch_up", %{"after" => 0})
    assert_reply ref, :ok, %{messages: [%{seq: 1}, %{seq: 2}], more: false}
  end

  test "a second tab sees a chat that the first one starts", ctx do
    {:ok, _, _socket} = open(ctx)
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("From the other tab"))
    assert_push "message", %{seq: 1, body: "From the other tab"}
  end

  test "another token sees none of it", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {other, _} = Token.new()
    assert {:ok, %{messages: []}, _socket} = open(ctx, 0, other)

    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Private"))
    refute_push "message", _
  end

  test "the server decides who sent a message", ctx do
    {:ok, _, socket} = open(ctx)

    forged = Map.merge(message("Hello"), %{"sender" => "staff", "user_id" => ctx.owner.id})
    ref = push(socket, "send", forged)
    assert_reply ref, :ok, %{message: %{sender: :customer}}
  end

  test "typing goes to the other side only", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, _, socket} = open(ctx)

    Chats.typing(chat, {:staff, ctx.owner})
    assert_push "typing", %{name: "Olive"}

    Chats.subscribe(chat)
    push(socket, "typing", %{})
    assert_receive {:typing, :customer}
    refute_push "typing", _
  end

  test "a customer always knows whether someone has their chat", ctx do
    {:ok, %{holder: nil}, socket} = open(ctx)
    ref = push(socket, "send", message("Hello"))
    assert_reply ref, :ok, _
    assert_push "holder", %{status: :queued, name: nil, version: 1}

    [chat] = Chats.list_chats(ctx.staff)
    {:ok, chat} = Assignments.take(ctx.staff, chat)
    assert_push "holder", %{status: :assigned, version: 2} = holder

    assert Map.delete(holder, :started) ==
             %{status: :assigned, version: 2, name: "Olive", contact: false, rating: nil}

    {:ok, _} = Assignments.close(ctx.staff, chat)
    assert_push "holder", %{status: :closed, name: nil}
    assert {:ok, %{holder: %{status: :closed, version: 3}}, _} = open(ctx)
  end

  test "bad requests are refused and do not end the chat", ctx do
    assert {:error, %{reason: "not_found"}} = open(ctx, 0, "short")
    assert {:error, %{reason: "bad_request"}} = open(ctx, -1)
    assert {:error, %{reason: "bad_request"}} = open(ctx, "0")

    {:ok, _, socket} = open(ctx)

    for {event, params} <- [
          {"send", message("   ")},
          {"send", %{message("Hi") | "id" => "not-an-id"}},
          {"send", %{message("Hi") | "body" => ["Hi"]}},
          {"send", %{}},
          {"catch_up", %{"after" => 99_999_999_999}},
          {"unknown", %{}}
        ] do
      ref = push(socket, event, params)
      assert_reply ref, :error, %{reason: _}
    end

    ref = push(socket, "send", message("Still works"))
    assert_reply ref, :ok, _
  end

  test "a private note is never sent to the customer", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, _, socket} = open(ctx)
    {:ok, _} = Chats.add_note(ctx.staff, chat, text("Only for us"))
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("For you"))

    assert_push "message", %{body: "For you", seq: 2}
    refute_push _any, %{body: "Only for us"}, 100
    ref = push(socket, "catch_up", %{"after" => 0})
    assert_reply ref, :ok, %{messages: messages}
    assert Enum.map(messages, & &1.body) == ["Hello", "For you"]
  end

  test "the customer hears when the company closes, and can leave a contact", ctx do
    {:ok, page, socket} = open(ctx)
    assert page.opening == %{open: true, opens_at: nil, message: nil}

    day = Date.utc_today() |> Date.add(2) |> Date.day_of_week()
    days = %{to_string(day) => %{"open" => "true", "from" => "10:00", "to" => "11:00"}}
    attrs = %{"limited" => "true", "days" => days, "closed_message" => "Back soon"}
    {:ok, _} = Wicketdesk.Companies.update_hours(ctx.staff, attrs)
    assert_push "opening", %{open: false, opens_at: %DateTime{}, message: "Back soon"}

    ref = push(socket, "send", Map.put(message("Hello"), "contact", "rae@mail.example"))
    assert_reply ref, :ok, _
    assert_push "holder", %{status: :queued, contact: true}
    assert [%{customer_contact: "rae@mail.example"}] = Chats.list_chats(ctx.staff)
  end

  test "a closed chat can be rated, and the page learns that it is saved", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, _, socket} = open(ctx)

    early = push(socket, "rate", %{"version" => chat.version, "good" => true, "comment" => ""})
    assert_reply early, :error, %{reason: "not_accepted"}

    {:ok, chat} = Assignments.close(ctx.staff, chat)
    params = %{"version" => chat.version, "good" => true, "comment" => "Kind"}
    ref = push(socket, "rate", params)
    assert_reply ref, :ok
    assert_push "holder", %{status: :closed, rating: %{good: true, comment: "Kind"}}

    assert {:ok, %{holder: %{rating: %{good: true}}}, _} = open(ctx)

    for wrong <- [%{}, %{params | "good" => "yes"}, %{params | "comment" => %{}}] do
      ref = push(socket, "rate", wrong)
      assert_reply ref, :error, %{reason: _}
    end
  end
end
