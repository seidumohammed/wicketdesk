defmodule Wicketdesk.AssignmentsRaceTest do
  @moduledoc "Many people and routers acting at the same moment."
  use ExUnit.Case, async: false

  import Ecto.Query
  import Wicketdesk.AccountsFixtures
  import Wicketdesk.ChatsFixtures
  import Wicketdesk.RaceHelpers

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.{Assignments, Chats, Companies, Repo}
  alias Wicketdesk.Chats.{Chat, Event}

  @rounds 5

  defp new_chats(owner, count) do
    for _ <- 1..count, do: chat_fixture(customer_fixture(owner.company), scope(owner))
  end

  defp agents(owner, count), do: for(_ <- 1..count, do: staff_fixture(owner.company, :agent))

  defp held(owner) do
    outside_sandbox(fn ->
      Repo.all(
        from c in Chat,
          where: c.company_id == ^owner.company_id and c.status == :assigned,
          group_by: c.agent_id,
          select: {c.agent_id, count()}
      )
    end)
  end

  defp kinds(owner) do
    outside_sandbox(fn ->
      Repo.all(from e in Event, where: e.company_id == ^owner.company_id, select: e.kind)
    end)
    |> Enum.frequencies()
  end

  defp set_deadline(user, seconds) do
    Repo.update_all(from(u in User, where: u.id == ^user.id),
      set: [away_deadline: DateTime.add(DateTime.utc_now(), seconds)]
    )
  end

  test "eight agents want one chat and exactly one gets it" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        {agents, [chat]} = outside_sandbox(fn -> {agents(owner, 8), new_chats(owner, 1)} end)

        results =
          at_the_same_time(for a <- agents, do: fn -> Assignments.take(scope(a), chat) end)

        assert [{:ok, won}] = Enum.filter(results, &match?({:ok, _}, &1))
        assert Enum.count(results, &(&1 == {:error, :changed})) == 7
        assert held(owner) == [{won.agent_id, 1}]

        moves = from e in Event, where: e.chat_id == ^chat.id and e.kind == :taken
        assert [%{agent_id: id}] = outside_sandbox(fn -> Repo.all(moves) end)
        assert id == won.agent_id
      end)
    end
  end

  test "eight chats taken at once by one agent stop at the limit of four" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        chats = outside_sandbox(fn -> new_chats(owner, 8) end)

        results =
          at_the_same_time(for c <- chats, do: fn -> Assignments.take(scope(owner), c) end)

        assert Enum.count(results, &match?({:ok, _}, &1)) == 4
        assert Enum.count(results, &(&1 == {:error, :full})) == 4
        assert held(owner) == [{owner.id, 4}]
      end)
    end
  end

  test "several routers at once give every chat to one person, within the limits" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        agents =
          outside_sandbox(fn ->
            new_chats(owner, 10)
            agents(owner, 2)
          end)

        ids = Enum.map(agents, & &1.id)
        share = fn -> Assignments.share_out(owner.company_id, ids) end
        assert at_the_same_time(List.duplicate(share, 4)) == List.duplicate({:ok, nil}, 4)
        assert Enum.sort(held(owner)) == Enum.map(Enum.sort(ids), &{&1, 4})
      end)
    end
  end

  test "several routers hand over the same chats exactly once" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        colleagues =
          outside_sandbox(fn ->
            for chat <- new_chats(owner, 4), do: {:ok, _} = Assignments.take(scope(owner), chat)
            set_deadline(owner, -1)
            agents(owner, 2)
          end)

        ids = Enum.map(colleagues, & &1.id)
        share = fn -> Assignments.share_out(owner.company_id, ids) end
        for result <- at_the_same_time(List.duplicate(share, 4)), do: assert({:ok, _} = result)

        assert Enum.sort(held(owner)) == Enum.map(Enum.sort(ids), &{&1, 2})
        assert kinds(owner) == %{queued: 4, taken: 4, handed_over: 4, assigned: 4}
      end)
    end
  end

  test "coming back at the last moment keeps all chats or loses each one once" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        outside_sandbox(fn ->
          for chat <- new_chats(owner, 4), do: {:ok, _} = Assignments.take(scope(owner), chat)
          set_deadline(owner, -1)
        end)

        late = fn -> Assignments.share_out(owner.company_id, []) end
        back = fn -> Assignments.share_out(owner.company_id, [owner.id]) end
        assert [{:ok, _}, {:ok, _}] = at_the_same_time([late, back])

        # Whatever the order was, everything ends with the one who is back.
        assert {:ok, nil} = outside_sandbox(back)
        assert held(owner) == [{owner.id, 4}]
        kinds = kinds(owner)
        assert kinds[:handed_over] == kinds[:assigned]
        assert Map.get(kinds, :handed_over, 0) <= 4
      end)
    end
  end

  test "someone turned off while chats arrive ends with none" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        {[agent], chats} = outside_sandbox(fn -> {agents(owner, 1), new_chats(owner, 4)} end)

        give = for c <- chats, do: fn -> Assignments.assign(c, agent.id) end
        turn_off = fn -> Companies.turn_off(scope(owner), agent.id) end
        assert {:ok, _} = [turn_off | give] |> at_the_same_time() |> hd()
        assert held(owner) == []
      end)
    end
  end

  test "a reply and a takeover at the same moment are never both half done" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        {[agent], chat} =
          outside_sandbox(fn ->
            {agents(owner, 1), taken_chat_fixture(customer_fixture(owner.company), scope(owner))}
          end)

        [reply, take] =
          at_the_same_time([
            fn -> Chats.send_from_staff(scope(owner), chat, text("Hi")) end,
            fn -> Assignments.take(scope(agent), chat) end
          ])

        assert {:ok, _} = take
        saved = outside_sandbox(fn -> Chats.messages_after(scope(owner), chat, 1) end)

        case reply do
          {:ok, _} -> assert length(saved) == 1
          {:error, :moved} -> assert saved == []
        end
      end)
    end
  end
end
