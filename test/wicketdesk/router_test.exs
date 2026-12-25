defmodule Wicketdesk.RouterTest do
  # Not async: the routers are processes of their own that share this
  # test's connection.
  use Wicketdesk.DataCase, async: false

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.Assignments.Router
  alias Wicketdesk.{Assignments, Companies, Presence}
  alias Wicketdesk.Chats.Chat

  setup do
    Application.put_env(:wicketdesk, :start_routers, true)
    owner = owner_fixture()

    on_exit(fn ->
      Application.put_env(:wicketdesk, :start_routers, false)
      stop_router(owner.company_id)
    end)

    %{owner: owner, staff: scope(owner)}
  end

  defp stop_router(company_id) do
    if pid = Router.whereis(company_id),
      do: DynamicSupervisor.terminate_child(Wicketdesk.Assignments.Supervisor, pid)
  end

  # A process that stands for an open page.
  defp open_page(user) do
    page = spawn(fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Process.exit(page, :kill) end)
    :ok = Presence.join(page, user)
    page
  end

  defp eventually(check, tries \\ 100) do
    cond do
      check.() ->
        true

      tries == 0 ->
        flunk("it did not happen in time")

      true ->
        Process.sleep(20)
        eventually(check, tries - 1)
    end
  end

  defp new_chat(ctx), do: chat_fixture(customer_fixture(ctx.owner.company), ctx.staff)
  defp status(chat), do: Repo.get!(Chat, chat.id).status

  # Waits until the router has dealt with everything it was sent.
  defp settle(ctx), do: ctx.owner.company_id |> Router.whereis() |> :sys.get_state()

  test "a chat waits until someone is online", ctx do
    chat = new_chat(ctx)
    settle(ctx)
    assert status(chat) == :queued

    open_page(ctx.owner)
    eventually(fn -> status(chat) == :assigned end)
  end

  test "closing one of two pages does not make someone offline", ctx do
    first = open_page(ctx.owner)
    open_page(ctx.owner)
    Process.exit(first, :kill)
    Process.sleep(50)
    assert MapSet.member?(Presence.online_ids(ctx.owner.company_id), ctx.owner.id)
    chat = new_chat(ctx)
    eventually(fn -> status(chat) == :assigned end)
  end

  test "room from closing, a new limit or coming back is used at once", ctx do
    {:ok, _} = Companies.update_company(ctx.staff, %{"chat_limit" => "1"})
    open_page(ctx.owner)
    [one, two, three, four] = for _ <- 1..4, do: new_chat(ctx)
    eventually(fn -> status(one) == :assigned end)
    settle(ctx)
    assert status(two) == :queued

    {:ok, _} = Assignments.close(ctx.staff, Repo.get!(Chat, one.id))
    eventually(fn -> status(two) == :assigned end)

    {:ok, _} = Companies.update_company(ctx.staff, %{"chat_limit" => "2"})
    eventually(fn -> status(three) == :assigned end)

    :ok = Assignments.set_accepting(ctx.staff, false)
    {:ok, _} = Companies.update_company(ctx.staff, %{"chat_limit" => "3"})
    settle(ctx)
    assert status(four) == :queued
    :ok = Assignments.set_accepting(ctx.staff, true)
    eventually(fn -> status(four) == :assigned end)
  end

  test "a router that crashes comes back and reads the queue again", ctx do
    # Not told about these, as if it crashed before it could act.
    Application.put_env(:wicketdesk, :start_routers, false)
    chat = new_chat(ctx)
    open_page(ctx.owner)
    Application.put_env(:wicketdesk, :start_routers, true)

    Router.notify(ctx.owner.company_id)
    eventually(fn -> status(chat) == :assigned end)
    old = Router.whereis(ctx.owner.company_id)

    :sys.suspend(old)
    waiting = new_chat(ctx)
    assert status(waiting) == :queued
    Process.exit(old, :kill)

    eventually(fn -> status(waiting) == :assigned end)
    assert Router.whereis(ctx.owner.company_id) not in [nil, old]
  end

  test "chats that waited while closed are given out when it opens", ctx do
    # The day has changed here if a test runs just before midnight, so the
    # company simply opens at the start of every day.
    all = Map.new(1..7, &{to_string(&1), ["00:00", "00:00"]})

    Repo.update_all(from(c in Wicketdesk.Companies.Company),
      set: [hours: %{"1" => ["10:00", "10:00"]}]
    )

    open_page(ctx.owner)
    chat = new_chat(ctx)
    settle(ctx)
    assert status(chat) == :queued

    # The timer sends this at the opening.
    Repo.update_all(from(c in Wicketdesk.Companies.Company), set: [hours: all])
    send(Router.whereis(ctx.owner.company_id), :time_passed)
    eventually(fn -> status(chat) == :assigned end)
  end

  describe "someone goes offline" do
    setup ctx do
      Application.put_env(:wicketdesk, :handover_ms, 400)
      started = Application.fetch_env!(:wicketdesk, :started_at)

      on_exit(fn ->
        Application.put_env(:wicketdesk, :handover_ms, 30_000)
        Application.put_env(:wicketdesk, :started_at, started)
      end)

      Application.put_env(:wicketdesk, :started_at, DateTime.add(DateTime.utc_now(), -60))
      page = open_page(ctx.owner)
      chat = new_chat(ctx)
      eventually(fn -> status(chat) == :assigned end)
      %{page: page, chat: chat, colleague: staff_fixture(ctx.owner.company, :agent)}
    end

    defp holder(chat), do: Repo.get!(Chat, chat.id).agent_id
    defp away?(user), do: Repo.reload!(user).away_deadline != nil

    test "their chat goes to a colleague after the deadline", ctx do
      open_page(ctx.colleague)
      Process.exit(ctx.page, :kill)
      eventually(fn -> away?(ctx.owner) end)
      assert holder(ctx.chat) == ctx.owner.id
      eventually(fn -> holder(ctx.chat) == ctx.colleague.id end)
    end

    test "nothing moves if they are back in time", ctx do
      open_page(ctx.colleague)
      Process.exit(ctx.page, :kill)
      eventually(fn -> away?(ctx.owner) end)
      open_page(ctx.owner)
      eventually(fn -> not away?(ctx.owner) end)
      Process.sleep(500)
      assert holder(ctx.chat) == ctx.owner.id
    end

    test "a router that crashes during the countdown still finishes it", ctx do
      open_page(ctx.colleague)
      Process.exit(ctx.page, :kill)
      eventually(fn -> away?(ctx.owner) end)

      # Suspending first lets a query end. Killing it in the middle would also
      # end the one connection that this test shares with the router.
      router = Router.whereis(ctx.owner.company_id)
      :sys.suspend(router)
      Process.exit(router, :kill)
      eventually(fn -> holder(ctx.chat) == ctx.colleague.id end)
    end
  end

  test "each company has one router, and it ends with the company", ctx do
    for _ <- 1..5, do: Router.notify(ctx.owner.company_id)
    pid = Router.whereis(ctx.owner.company_id)
    ref = Process.monitor(pid)

    Repo.delete_all(from c in Wicketdesk.Companies.Company, where: c.id == ^ctx.owner.company_id)
    Router.notify(ctx.owner.company_id)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
  end
end
