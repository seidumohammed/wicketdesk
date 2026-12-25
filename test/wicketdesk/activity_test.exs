defmodule Wicketdesk.ActivityTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Activity, Assignments, Chats, Companies}
  alias Wicketdesk.Activity.Action

  setup do
    owner = owner_fixture()
    %{owner: owner, staff: scope(owner), agent: staff_fixture(owner.company, :agent)}
  end

  defp kinds(scope, opts \\ []),
    do: scope |> Activity.list(opts) |> elem(0) |> Enum.map(& &1.kind)

  test "every change to the company is in the log, newest first", ctx do
    %{staff: staff, agent: agent} = ctx
    {:ok, _} = Companies.update_company(staff, %{"name" => "New Name"})
    {:ok, _} = Companies.update_company(staff, %{"name" => "New Name"})
    {:ok, reply} = Companies.save_reply(staff, %{"name" => "Hello", "body" => "Hi there"})
    {:ok, _} = Companies.delete_saved_reply(staff, reply.id)
    {:ok, _} = Companies.add_website(staff, "https://shop.example")
    {:ok, _} = Companies.remove_website(staff, "https://shop.example")
    {:ok, _} = Companies.change_role(staff, agent.id, "manager")
    {:ok, _} = Companies.turn_off(staff, agent.id)
    {:ok, _} = Companies.turn_on(staff, agent.id)

    {:ok, {invitation, _}} =
      Companies.invite(staff, %{"email" => "new@example.test", "role" => "agent"})

    {:ok, _} = Companies.cancel_invitation(staff, invitation.id)

    assert kinds(staff) == [
             :cancelled_invitation,
             :invited,
             :turned_on,
             :turned_off,
             :changed_role,
             :removed_website,
             :added_website,
             :deleted_reply,
             :saved_reply,
             :changed_company
           ]
  end

  test "a refused change is not in the log", ctx do
    assert {:error, _} = Companies.turn_off(scope(ctx.agent), ctx.owner.id)
    assert {:error, _} = Companies.update_company(ctx.staff, %{"name" => ""})
    assert {:error, _} = Companies.add_website(ctx.staff, "not a website")
    assert Repo.all(Action) == []
  end

  test "moves of chats are there, and one person's part can be chosen", ctx do
    chat = taken_chat_fixture(customer_fixture(ctx.owner.company), scope(ctx.agent))
    {:ok, _} = Assignments.close(scope(ctx.agent), chat)
    {:ok, _} = Companies.update_company(ctx.staff, %{"name" => "New Name"})

    assert kinds(ctx.staff) == [:changed_company, :closed, :taken]
    assert kinds(ctx.staff, user_id: ctx.agent.id) == [:closed, :taken]
    assert kinds(ctx.staff, user_id: ctx.owner.id) == [:changed_company]
  end

  test "another company's log is never shown, and agents cannot read any", ctx do
    {:ok, _} = Companies.update_company(ctx.staff, %{"name" => "New Name"})
    assert Activity.list(scope(owner_fixture())) == {[], false}
    assert_raise MatchError, fn -> Activity.list(scope(ctx.agent)) end
  end

  test "pages neither repeat nor miss an entry, even at the same moment", ctx do
    now = DateTime.utc_now()
    chat = chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)

    for n <- 1..60 do
      at = DateTime.add(now, -div(n, 25), :second)
      Repo.insert!(%{action(ctx.owner) | inserted_at: at})

      Repo.insert!(%Chats.Event{
        company_id: chat.company_id,
        chat_id: chat.id,
        version: 100 + n,
        kind: :taken,
        agent_id: ctx.owner.id,
        inserted_at: at
      })
    end

    {first, true} = Activity.list(ctx.staff)
    before = fn page -> page |> List.last() |> Activity.cursor() |> Activity.parse_cursor() end
    {second, true} = Activity.list(ctx.staff, before: before.(first))
    {third, false} = Activity.list(ctx.staff, before: before.(second))

    all = Enum.map(first ++ second ++ third, &Activity.cursor/1)
    assert length(all) == 120
    assert Enum.uniq(all) == all
  end

  defp action(user), do: %Action{company_id: user.company_id, user_id: user.id, kind: :joined}

  test "a made-up place in the log is ignored" do
    for text <- [nil, "", "1-2", "1-5-1", "x-1-1", "9999999999999999-1-1x", %{}],
        do: assert(Activity.parse_cursor(text) == nil)
  end
end
