defmodule Wicketdesk.AssignmentsTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.{Assignments, Chats, Companies}
  alias Wicketdesk.Chats.{Chat, Event}

  setup do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent)
    %{owner: owner, agent: agent, staff: scope(owner), customer: customer_fixture(owner.company)}
  end

  defp new_chat(ctx), do: chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)
  defp now(chat), do: Repo.get!(Chat, chat.id)

  defp history(chat) do
    Repo.all(
      from e in Event,
        where: e.chat_id == ^chat.id,
        order_by: e.version,
        select: {e.version, e.kind, e.agent_id, e.by_id}
    )
  end

  test "every move is numbered and kept", ctx do
    {owner, agent} = {ctx.owner.id, ctx.agent.id}
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, chat} = Assignments.take(ctx.staff, chat)
    {:ok, chat} = Assignments.take(scope(ctx.agent), chat)
    {:ok, chat} = Assignments.close(scope(ctx.agent), chat)
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("One more thing"))

    assert history(chat) == [
             {1, :queued, nil, nil},
             {2, :taken, owner, owner},
             {3, :taken, agent, agent},
             {4, :closed, nil, agent},
             {5, :queued, nil, nil}
           ]

    assert %{status: :queued, version: 5, waiting_since: %DateTime{}} = now(chat)
  end

  test "more messages from a customer do not move their chat", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    {:ok, _} = Chats.send_from_customer(ctx.customer, text("Hello?"))
    assert now(chat).version == chat.version
    assert {:ok, _} = Chats.send_from_staff(ctx.staff, chat, text("Here"))
  end

  test "an action based on an old page is refused", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    {:ok, mine} = Assignments.take(ctx.staff, chat)
    assert Assignments.take(scope(ctx.agent), chat) == {:error, :changed}
    assert Assignments.take(ctx.staff, mine) == {:error, :changed}
    assert Assignments.close(scope(ctx.agent), mine) == {:error, :changed}

    {:ok, theirs} = Assignments.take(scope(ctx.agent), mine)
    assert Assignments.close(ctx.staff, mine) == {:error, :changed}
    assert Chats.send_from_staff(ctx.staff, mine, text("Hi")) == {:error, :moved}
    assert Chats.send_from_staff(ctx.staff, theirs, text("Hi")) == {:error, :moved}
    assert Chats.messages_after(ctx.staff, chat, 1) == []
  end

  test "a saved reply that is sent again gets its answer after the chat has moved", ctx do
    chat = taken_chat_fixture(ctx.customer, ctx.staff)
    reply = text("On its way")
    {:ok, first} = Chats.send_from_staff(ctx.staff, chat, reply)
    {:ok, _} = Assignments.take(scope(ctx.agent), chat)
    assert {:ok, again} = Chats.send_from_staff(ctx.staff, chat, reply)
    assert again.id == first.id
  end

  test "nobody goes over the limit, by hand or by the router", ctx do
    {:ok, _} = Companies.update_company(ctx.staff, %{"chat_limit" => "2"})
    [one, two, three] = for _ <- 1..3, do: new_chat(ctx)
    {:ok, one} = Assignments.take(ctx.staff, one)
    {:ok, _} = Assignments.take(ctx.staff, two)

    assert Assignments.take(ctx.staff, three) == {:error, :full}
    assert Assignments.assign(three, ctx.owner.id) == {:error, :full}

    {:ok, _} = Assignments.close(ctx.staff, one)
    assert {:ok, %{status: :assigned}} = Assignments.assign(three, ctx.owner.id)
  end

  test "the longest wait goes first, to whoever has the fewest chats", ctx do
    other = staff_fixture(ctx.owner.company, :agent)
    chats = for _ <- 1..4, do: new_chat(ctx)
    {:ok, _} = Assignments.take(scope(other), hd(chats))

    # The owner is not online, so gets nothing.
    {:ok, nil} = Assignments.share_out(ctx.owner.company_id, [ctx.agent.id, other.id])

    # The agent starts with fewer. Then they are level, and the agent has gone
    # longer without a new one only after the other's turn.
    assert Enum.map(chats, &now(&1).agent_id) ==
             [other.id, ctx.agent.id, other.id, ctx.agent.id]
  end

  test "people who are away, turned off or from another company get nothing", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)
    away = staff_fixture(ctx.owner.company, :agent)
    :ok = Assignments.set_accepting(scope(away), false)
    {:ok, _} = Companies.turn_off(ctx.staff, ctx.agent.id)
    stranger = owner_fixture()

    ids = [away.id, ctx.agent.id, stranger.id]
    assert Assignments.share_out(ctx.owner.company_id, ids) == {:ok, nil}
    assert now(chat).status == :queued

    # The checks under the lock say the same, whatever the router suggests.
    assert Assignments.assign(chat, away.id) == {:error, :away}
    assert Assignments.assign(chat, ctx.agent.id) == {:error, :not_allowed}
    assert Assignments.assign(chat, stranger.id) == {:error, :not_allowed}
    assert Assignments.take(scope(stranger), chat) == {:error, :not_found}

    # Being away stops new chats from arriving, not a choice to take one.
    assert {:ok, _} = Assignments.take(scope(away), chat)
  end

  test "turning someone off puts their customers back in their old place", ctx do
    first = new_chat(ctx)
    second = new_chat(ctx)
    {:ok, _} = Assignments.take(scope(ctx.agent), first)
    {:ok, _} = Companies.turn_off(ctx.staff, ctx.agent.id)

    assert %{status: :queued, agent_id: nil, queued_at: place} = now(first)
    assert place == first.queued_at
    assert {3, :released, nil, nil} in history(first)

    {:ok, next} = Assignments.take_next(ctx.staff)
    assert next.id == first.id
    {:ok, next} = Assignments.take_next(ctx.staff)
    assert next.id == second.id
    assert Assignments.take_next(ctx.staff) == {:error, :nobody_waiting}
  end

  test "the router finishes a turning-off that was cut short", ctx do
    chat = taken_chat_fixture(ctx.customer, scope(ctx.agent))
    now = DateTime.utc_now(:second)
    Repo.update_all(from(u in User, where: u.id == ^ctx.agent.id), set: [deactivated_at: now])

    {:ok, nil} = Assignments.share_out(ctx.owner.company_id, [ctx.owner.id])
    assert now(chat).agent_id == ctx.owner.id
  end

  describe "going offline" do
    setup ctx do
      %{chat: taken_chat_fixture(ctx.customer, scope(ctx.agent)), id: ctx.owner.company_id}
    end

    defp set_deadline(user, seconds) do
      deadline = DateTime.add(DateTime.utc_now(), seconds)
      Repo.update_all(from(u in User, where: u.id == ^user.id), set: [away_deadline: deadline])
      deadline
    end

    defp deadline(user), do: Repo.get!(User, user.id).away_deadline

    test "a deadline is saved once, and coming back removes it", ctx do
      assert {:ok, deadline} = Assignments.share_out(ctx.id, [ctx.owner.id])
      assert_in_delta DateTime.diff(deadline, DateTime.utc_now(), :millisecond), 30_000, 5_000
      assert Assignments.share_out(ctx.id, [ctx.owner.id]) == {:ok, deadline}
      assert Assignments.away_deadlines(ctx.staff) == %{ctx.agent.id => deadline}

      assert Assignments.share_out(ctx.id, [ctx.agent.id]) == {:ok, nil}
      assert deadline(ctx.agent) == nil
      assert now(ctx.chat).version == ctx.chat.version
    end

    test "after the deadline a colleague has the chat, ahead of newer ones", ctx do
      {:ok, _} = Companies.update_company(ctx.staff, %{"chat_limit" => "1"})
      newer = new_chat(ctx)
      set_deadline(ctx.agent, -1)

      assert Assignments.share_out(ctx.id, [ctx.owner.id]) == {:ok, nil}
      assert %{agent_id: agent_id, queued_at: place} = now(ctx.chat)
      assert {agent_id, place} == {ctx.owner.id, ctx.chat.queued_at}
      assert now(newer).status == :queued
      assert {3, :handed_over, nil, nil} in history(ctx.chat)
    end

    test "with nobody free the customer waits", ctx do
      set_deadline(ctx.agent, -1)
      assert Assignments.share_out(ctx.id, []) == {:ok, nil}
      assert now(ctx.chat).status == :queued
      assert deadline(ctx.agent) == nil
    end

    test "someone who is back, or not late yet, keeps the chat", ctx do
      assert Assignments.release_absent(ctx.chat) == {:error, :back}
      set_deadline(ctx.agent, 5)
      assert Assignments.release_absent(ctx.chat) == {:error, :back}
      set_deadline(ctx.agent, -1)
      assert {:ok, _} = Assignments.release_absent(ctx.chat)
      assert Assignments.release_absent(ctx.chat) == {:error, :changed}
    end

    test "after a restart an old deadline is moved, not used", ctx do
      set_deadline(ctx.agent, -60)
      soon = DateTime.add(DateTime.utc_now(), 20)
      assert Assignments.share_out(ctx.id, [ctx.owner.id], soon) == {:ok, soon}
      assert now(ctx.chat).agent_id == ctx.agent.id
    end

    test "one company's router leaves the others alone", ctx do
      other = owner_fixture()
      late = set_deadline(ctx.agent, -1)
      assert Assignments.share_out(other.company_id, [other.id]) == {:ok, nil}
      assert deadline(ctx.agent) == late
      assert now(ctx.chat).agent_id == ctx.agent.id
    end
  end

  test "the database refuses a chat that is waiting and held at once", ctx do
    chat = chat_fixture(ctx.customer, ctx.staff)

    assert_raise Ecto.ConstraintError, ~r/status_fits/, fn ->
      chat |> Ecto.Changeset.change(agent_id: ctx.agent.id) |> Repo.update()
    end
  end

  test "a limit outside 1 to 20 is refused", ctx do
    for limit <- ["0", "21", "many"] do
      assert {:error, changeset} = Companies.update_company(ctx.staff, %{"chat_limit" => limit})
      assert %{chat_limit: [_]} = errors_on(changeset)
    end
  end
end
