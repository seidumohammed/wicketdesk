defmodule WicketdeskWeb.CustomerChannelTest do
  use Wicketdesk.DataCase, async: true

  import Phoenix.ChannelTest
  import Wicketdesk.ChatsFixtures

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
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, _, _socket} = open(ctx)
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat.id, text("Hi Rae"))

    assert_push "message", %{seq: 2, sender: :staff} = reply
    assert reply.name == "Olive"
    assert reply |> Map.keys() |> Enum.sort() == [:body, :name, :sender, :sent_at, :seq]
  end

  test "coming back brings only what was missed", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat.id, text("While you were away"))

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
    chat = chat_fixture(ctx.customer, ctx.staff)
    {other, _} = Token.new()
    assert {:ok, %{messages: []}, _socket} = open(ctx, 0, other)

    {:ok, _} = Chats.send_from_staff(ctx.staff, chat.id, text("Private"))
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

  test "the chat ends when its demo is deleted" do
    {:ok, owner} = Wicketdesk.Demo.start()
    {token, _} = Token.new()

    {:ok, _, socket} = open(%{owner: owner, token: token})
    Process.unlink(socket.channel_pid)
    Wicketdesk.Demo.remove(owner.company_id)
    assert_push "ended", %{}
    assert {:error, %{reason: "not_found"}} = open(%{owner: owner, token: token})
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
end
