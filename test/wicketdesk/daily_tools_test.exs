defmodule Wicketdesk.DailyToolsTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Assignments, Chats, Companies, Presence, Search}
  alias Wicketdesk.Chats.Note
  alias Wicketdesk.Companies.SavedReply

  setup do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent, %{name: "Ari Agent"})
    customer = customer_fixture(owner.company)
    chat = taken_chat_fixture(customer, scope(owner), "My monstera is drooping")
    other = owner_fixture()

    %{
      owner: scope(owner),
      agent: scope(agent),
      customer: customer,
      chat: chat,
      stranger: scope(other)
    }
  end

  defp online(scope) do
    page = spawn(fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Process.exit(page, :kill) end)
    :ok = Presence.join(page, scope.user)
  end

  describe "private notes" do
    test "are kept in their place between messages", ctx do
      {:ok, one} = Chats.add_note(ctx.agent, ctx.chat, text("Regular customer"))
      {:ok, _} = Chats.send_from_staff(ctx.owner, ctx.chat, text("Is it near a window?"))
      {:ok, two} = Chats.add_note(ctx.owner, ctx.chat, text("Ask about watering"))

      messages = Chats.recent_messages(ctx.owner, ctx.chat)
      items = Chats.with_notes(ctx.owner, ctx.chat, messages)

      assert Enum.map(items, & &1.body) ==
               ["My monstera is drooping", one.body, "Is it near a window?", two.body]

      # Loading earlier messages does not show the later notes again.
      [first | _] = messages
      assert [_, %Note{id: id}] = Chats.with_notes(ctx.owner, ctx.chat, [first], 2)
      assert id == one.id
    end

    test "never reach the customer", ctx do
      Chats.subscribe(ctx.customer)
      {:ok, _} = Chats.add_note(ctx.owner, ctx.chat, text("Secret note"))
      refute_receive _anything, 100
      assert [%{body: "My monstera is drooping"}] = Chats.customer_messages(ctx.customer, 0)
    end

    test "do not count as an answer or change who has the chat", ctx do
      {:ok, _} = Chats.add_note(ctx.agent, ctx.chat, text("Looking into it"))
      {:ok, chat} = Chats.get_chat(ctx.owner, ctx.chat.id)
      assert {chat.version, chat.last_seq} == {ctx.chat.version, ctx.chat.last_seq}
      assert chat.waiting_since
    end

    test "sent twice are saved once", ctx do
      attrs = text("Once")
      {:ok, note} = Chats.add_note(ctx.agent, ctx.chat, attrs)
      {:ok, again} = Chats.add_note(ctx.agent, ctx.chat, attrs)
      assert again.id == note.id
      assert Chats.noted?(ctx.agent, ctx.chat, attrs.client_id)
      refute Chats.noted?(ctx.owner, ctx.chat, attrs.client_id)
      refute Chats.noted?(ctx.agent, ctx.chat, "nonsense")
    end

    test "are refused from others and when empty", ctx do
      assert Chats.add_note(ctx.stranger, ctx.chat, text("Hi")) == {:error, :not_found}
      assert {:error, %Ecto.Changeset{}} = Chats.add_note(ctx.owner, ctx.chat, text("  "))
      {:ok, _} = Companies.turn_off(ctx.owner, ctx.agent.user.id)
      assert Chats.add_note(ctx.agent, ctx.chat, text("Hi")) == {:error, :not_allowed}
    end
  end

  describe "tags" do
    test "are tidied, sorted and not repeated", ctx do
      {:ok, _} = Chats.add_tag(ctx.agent, ctx.chat, "  Plant   Care ")
      {:ok, _} = Chats.add_tag(ctx.owner, ctx.chat, "delivery")
      {:ok, chat} = Chats.add_tag(ctx.owner, ctx.chat, "DELIVERY")
      assert chat.tags == ["delivery", "plant care"]
      assert Chats.known_tags(ctx.owner) == ["delivery", "plant care"]
      assert Chats.known_tags(ctx.stranger) == []

      {:ok, chat} = Chats.remove_tag(ctx.owner, chat, "delivery")
      assert chat.tags == ["plant care"]
    end

    test "have limits, and belong to one company", ctx do
      assert {:error, "Write a tag" <> _} = Chats.add_tag(ctx.owner, ctx.chat, " ")

      assert {:error, "A tag has" <> _} =
               Chats.add_tag(ctx.owner, ctx.chat, String.duplicate("a", 31))

      for n <- 1..8, do: {:ok, _} = Chats.add_tag(ctx.owner, ctx.chat, "tag #{n}")
      assert {:error, "A chat has" <> _} = Chats.add_tag(ctx.owner, ctx.chat, "one more")
      assert Chats.add_tag(ctx.stranger, ctx.chat, "mine") == {:error, :not_found}
    end
  end

  describe "passing a chat on" do
    test "moves it with the note, and the history says so", ctx do
      online(ctx.agent)
      agent_id = ctx.agent.user.id
      assert [%{id: ^agent_id, held: 0, limit: 4}] = Assignments.free_colleagues(ctx.owner)

      {:ok, chat} = Assignments.pass(ctx.owner, ctx.chat, agent_id, text("Knows about plants"))
      assert {chat.agent_id, chat.version} == {agent_id, ctx.chat.version + 1}
      assert chat.queued_at == ctx.chat.queued_at

      assert [%{kind: :queued}, %{kind: :taken}, %{kind: :passed} = move] =
               Chats.history(ctx.agent, chat)

      assert {move.agent.id, move.by.id} == {agent_id, ctx.owner.user.id}
      assert [%{body: "Knows about plants"}] = Repo.all(Note)
      assert Assignments.pass(ctx.owner, ctx.chat, agent_id) == {:error, :changed}
    end

    test "is refused to someone who cannot take it, and saves no note", ctx do
      id = ctx.agent.user.id
      note = text("Please help")
      assert Assignments.pass(ctx.owner, ctx.chat, id, note) == {:error, :away}

      online(ctx.agent)
      :ok = Assignments.set_accepting(ctx.agent, false)
      assert Assignments.pass(ctx.owner, ctx.chat, id, note) == {:error, :away}
      assert Assignments.free_colleagues(ctx.owner) == []

      :ok = Assignments.set_accepting(ctx.agent, true)
      {:ok, _} = Companies.update_company(ctx.owner, %{"chat_limit" => "1"})
      taken_chat_fixture(customer_fixture(ctx.owner.company), ctx.agent)
      assert Assignments.pass(ctx.owner, ctx.chat, id, note) == {:error, :full}

      online(ctx.stranger)

      assert Assignments.pass(ctx.owner, ctx.chat, ctx.stranger.user.id, note) ==
               {:error, :not_allowed}

      assert Repo.all(Note) == []
      {:ok, chat} = Chats.get_chat(ctx.owner, ctx.chat.id)
      assert chat.agent_id == ctx.owner.user.id
    end

    test "only works for the person who has it", ctx do
      online(ctx.owner)
      assert Assignments.pass(ctx.agent, ctx.chat, ctx.owner.user.id) == {:error, :changed}
      assert Assignments.pass(ctx.owner, ctx.chat, ctx.owner.user.id) == {:error, :not_allowed}
    end
  end

  describe "saved replies" do
    test "are changed by managers and read by everyone", ctx do
      attrs = %{"name" => "Hello", "body" => "Hi {name}, how can I help?"}
      {:ok, reply} = Companies.save_reply(ctx.owner, attrs)
      assert [%{name: "Hello"}] = Companies.list_saved_replies(ctx.agent)
      assert SavedReply.fill(reply, "Rae") == "Hi Rae, how can I help?"
      assert SavedReply.fill(reply, nil) == "Hi there, how can I help?"

      assert {:error, %{errors: [name: _]}} =
               Companies.save_reply(ctx.owner, %{attrs | "name" => "hello"})

      {:ok, reply} = Companies.save_reply(ctx.owner, reply, %{"body" => "Hello!"})
      assert reply.body == "Hello!"

      assert Companies.save_reply(ctx.agent, attrs) == {:error, :not_allowed}
      assert Companies.delete_saved_reply(ctx.agent, reply.id) == {:error, :not_allowed}
      assert Companies.save_reply(ctx.stranger, reply, attrs) == {:error, :not_found}
      assert Companies.delete_saved_reply(ctx.stranger, reply.id) == {:error, :not_found}
      assert Companies.list_saved_replies(ctx.stranger) == []
      assert {:ok, _} = Companies.delete_saved_reply(ctx.owner, reply.id)
    end
  end

  describe "search" do
    defp found(scope, text), do: scope |> Search.chats(text) |> Enum.map(& &1.chat.id)

    test "finds messages, notes, names, contacts and tags", ctx do
      attrs =
        Map.merge(text("Hello"), %{customer_name: "Zoë", customer_contact: "zoe@mail.example"})

      {:ok, message} = Chats.send_from_customer(customer_fixture(ctx.owner.company), attrs)
      {:ok, zoe} = Chats.get_chat(ctx.owner, message.chat_id)
      {:ok, _} = Chats.add_note(ctx.agent, zoe, text("Refund promised"))
      {:ok, _} = Chats.add_tag(ctx.agent, zoe, "billing")

      for text <- ["Monstera", "monst", "droop mons", "monstera & drooping!"],
          do: assert({text, found(ctx.agent, text)} == {text, [ctx.chat.id]})

      for text <- ["refund", "zoë", "zoe@mail", "Billing"],
          do: assert({text, found(ctx.agent, text)} == {text, [zoe.id]})

      assert [%{kind: :tag}] = Search.tagged(ctx.agent, "billing")
      assert found(ctx.agent, "monstera refund") == []
    end

    test "shows the words it found, and only those are marked", ctx do
      assert [%{kind: :message, parts: parts}] = Search.chats(ctx.owner, "monstera")
      assert parts == [text: "My ", found: "monstera", text: " is drooping"]
    end

    test "never shows another company's chats", ctx do
      {:ok, _} = Chats.add_note(ctx.owner, ctx.chat, text("Refund"))
      {:ok, _} = Chats.add_tag(ctx.owner, ctx.chat, "urgent")

      for text <- ["monstera", "refund", "Rae", "urgent"],
          do: assert(found(ctx.stranger, text) == [])

      assert Search.tagged(ctx.stranger, "urgent") == []
    end

    test "copes with any text", ctx do
      for text <- ["", "  ", "'", "a & | !", ":*", "%", "_", "\\", "((", "\0", "\"", "🌱", nil],
          do: assert(is_list(Search.chats(ctx.owner, text)))

      assert found(ctx.owner, "%") == []
    end
  end

  describe "closed" do
    # Open for one minute a week, two days from now.
    defp close(ctx) do
      day = Date.utc_today() |> Date.add(2) |> Date.day_of_week()
      days = %{to_string(day) => %{"open" => "true", "from" => "10:00", "to" => "10:01"}}
      attrs = %{"limited" => "true", "days" => days, "closed_message" => "Back soon"}
      {:ok, company} = Companies.update_hours(ctx.owner, attrs)
      company
    end

    test "new chats wait, but can be taken by hand", ctx do
      company = close(ctx)
      waiting = chat_fixture(customer_fixture(company), ctx.owner)
      agent_id = ctx.agent.user.id

      ids = [agent_id, ctx.owner.user.id]
      assert {:ok, %DateTime{} = opening} = Assignments.share_out(company.id, ids)
      assert opening == Wicketdesk.OpeningHours.next_opening(company)
      # Nobody is there to give chats to, so there is no reason to wake up.
      Assignments.close(ctx.owner, ctx.chat)
      assert Assignments.share_out(company.id, []) == {:ok, nil}

      assert {:ok, %{agent_id: ^agent_id}} = Assignments.take(ctx.agent, waiting)
    end

    test "only managers change the hours", ctx do
      assert Companies.update_hours(ctx.agent, %{}) == {:error, :not_allowed}
      assert {:error, _} = Companies.update_hours(ctx.owner, %{"limited" => "true"})
      close(ctx)
      assert {:ok, %{hours: nil}} = Companies.update_hours(ctx.owner, %{"limited" => "false"})
    end

    test "a way to reach the customer is kept and can be added later", ctx do
      attrs = Map.put(text("Hi"), :customer_contact, " rae@mail.example ")
      {:ok, _} = Chats.send_from_customer(ctx.customer, attrs)

      {:ok, _} =
        Chats.send_from_customer(ctx.customer, Map.put(text("Hm"), :customer_contact, ""))

      {:ok, chat} = Chats.get_chat(ctx.owner, ctx.chat.id)
      assert chat.customer_contact == "rae@mail.example"
      assert %{contact?: true} = Chats.customer_holder(ctx.customer)
    end
  end
end
