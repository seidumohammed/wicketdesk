defmodule Wicketdesk.ChatsTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.{Chat, Message}
  alias Wicketdesk.{Assignments, Companies, Token}

  setup do
    owner = owner_fixture()
    %{owner: owner, staff: scope(owner), customer: customer_fixture(owner.company)}
  end

  defp bodies(messages), do: Enum.map(messages, &{&1.seq, &1.body})

  test "both sides share one numbered list", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff, "Hello")
    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Hi Rae"))
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("A question"))

    expected = [{1, "Hello"}, {2, "Hi Rae"}, {3, "A question"}]
    assert bodies(Chats.recent_messages(ctx.staff, chat)) == expected
    assert bodies(Chats.customer_messages(ctx.customer, 0)) == expected
    assert bodies(Chats.customer_messages(ctx.customer, 2)) == [{3, "A question"}]
    assert bodies(Chats.recent_messages(ctx.staff, chat, before: 3)) == Enum.take(expected, 2)
  end

  test "sending the same message again returns the first copy", ctx do
    message = text("Only once")
    {:ok, first} = Chats.send_from_customer(ctx.customer, message)
    {:ok, again} = Chats.send_from_customer(ctx.customer, %{message | body: "Changed"})

    assert again.id == first.id
    assert again.body == "Only once"
    assert Repo.aggregate(Message, :count) == 1
  end

  test "an ID used by one side does not hide a message from the other", ctx do
    message = text("Hello")
    {:ok, first} = Chats.send_from_customer(ctx.customer, message)

    {:ok, chat} = Chats.get_chat(ctx.staff, first.chat_id)
    {:ok, chat} = Assignments.take(ctx.staff, chat)
    assert {:error, changeset} = Chats.send_from_staff(ctx.staff, chat, message)
    assert %{client_id: [_]} = errors_on(changeset)
  end

  test "text is trimmed, and empty or very long text is refused", ctx do
    {:ok, message} = Chats.send_from_customer(ctx.customer, text("  Hi\0 there \n"))
    assert message.body == "Hi there"

    long = String.duplicate("a", Message.max_length() + 1)

    for body <- ["  ", "\0", long, nil, 5] do
      assert {:error, %Ecto.Changeset{}} = Chats.send_from_customer(ctx.customer, text(body))
    end
  end

  test "a refused first message leaves no empty chat", ctx do
    assert {:error, _} = Chats.send_from_customer(ctx.customer, text(" "))

    bad_name = %{customer_name: String.duplicate("a", 81)}
    assert {:error, _} = Chats.send_from_customer(ctx.customer, text("Hello", bad_name))
    assert Repo.aggregate(Chat, :count) == 0
  end

  test "another company cannot read, list or answer a chat", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    other = scope(owner_fixture())

    assert Chats.list_chats(other) == []
    assert Chats.get_chat(other, chat.id) == {:error, :not_found}
    assert Chats.recent_messages(other, chat) == []
    assert Chats.messages_after(other, chat, 0) == []
    assert Chats.send_from_staff(other, chat, text("Hi")) == {:error, :not_found}
  end

  test "a customer reads only their own chat", ctx do
    chat_fixture(ctx.customer, ctx.staff)
    assert Chats.customer_messages(customer_fixture(ctx.owner.company), 0) == []

    # The same token at another company opens nothing.
    elsewhere = %{ctx.customer | company_id: owner_fixture().company_id}
    assert Chats.customer_messages(elsewhere, 0) == []
  end

  test "the database refuses a message that mixes two companies", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    other = owner_fixture()

    message = %Message{
      company_id: ctx.owner.company_id,
      chat_id: chat.id,
      user_id: other.id,
      sender: :staff,
      seq: 2,
      client_id: Ecto.UUID.generate(),
      body: "Wrong company"
    }

    assert_raise Ecto.ConstraintError, ~r/user_id/, fn -> Repo.insert(message) end
  end

  test "someone turned off can no longer answer", ctx do
    agent = staff_fixture(ctx.owner.company, :agent)
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, _} = Companies.turn_off(ctx.staff, agent.id)

    assert Chats.send_from_staff(scope(agent), chat, text("Hi")) == {:error, :not_allowed}
  end

  test "waiting starts with the first unanswered message and ends with a reply", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, first} = Chats.get_chat(ctx.staff, chat.id)
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("Anyone there?"))
    {:ok, second} = Chats.get_chat(ctx.staff, chat.id)
    assert first.waiting_since && second.waiting_since == first.waiting_since

    {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Yes"))
    assert {:ok, %{waiting_since: nil}} = Chats.get_chat(ctx.staff, chat.id)
  end

  test "the longest wait comes first, then answered chats", ctx do
    [answered, long, short] =
      for name <- ~w(Answered Long Short) do
        chat_fixture(customer_fixture(ctx.owner.company), ctx.staff, "Hello", name)
      end

    {:ok, answered} = Assignments.take(ctx.staff, answered)
    {:ok, _} = Chats.send_from_staff(ctx.staff, answered, text("Hi"))

    chats = Chats.list_chats(ctx.staff)
    assert Enum.map(chats, & &1.id) == [long.id, short.id, answered.id]
    assert Enum.map(chats, & &1.preview) == ["Hello", "Hello", "Hi"]
    assert Chats.sort_chats(Enum.reverse(chats)) == chats
  end

  test "a repeat is announced again, in case the first try was cut off", ctx do
    Chats.subscribe(ctx.customer)
    message = text("Hello")
    for _ <- 1..2, do: {:ok, _} = Chats.send_from_customer(ctx.customer, message)

    assert_receive {:message, %{seq: 1}}
    assert_receive {:message, %{seq: 1}}
  end

  test "identifying a customer needs a real company and a well-formed token", ctx do
    {token, hash} = Token.new()
    key = ctx.owner.company.chat_key
    assert {:ok, %{token_hash: ^hash}} = Chats.identify_customer(key, token)

    for {key, token} <- [
          {Ecto.UUID.generate(), token},
          {"nonsense", token},
          {key, "short"},
          {key, nil},
          {nil, token}
        ] do
      assert Chats.identify_customer(key, token) == :error
    end
  end

  test "the text of messages stays out of the logs", ctx do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        chat = taken_chat_fixture(ctx.customer, ctx.staff, "my secret order")
        {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("my secret reply"))
      end)

    assert log =~ "chats"
    refute log =~ "my secret"
  end
end
