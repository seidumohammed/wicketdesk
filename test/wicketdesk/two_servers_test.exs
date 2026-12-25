defmodule Wicketdesk.TwoServersTest do
  @moduledoc """
  Real servers with one database, which crash and restart.

  Each of them has a router for the company, so both try to move the same
  chats at the same moment.
  """
  use ExUnit.Case, async: true

  alias Wicketdesk.TestServer

  @moduletag timeout: 120_000

  # The one that stays up. It also creates the database, before any other
  # server looks for it.
  setup_all do
    %{second: start()}
  end

  setup ctx do
    first = start(if ctx[:alone], do: [], else: [ctx.second])
    {owner, [ama, esi]} = TestServer.call(first, :company, [["Ama One", "Esi Two"]])
    on_exit(fn -> TestServer.call(ctx.second, :delete_company, [owner]) end)
    %{first: first, owner: owner, id: owner.company_id, ama: ama, esi: esi}
  end

  defp start(others \\ [], settings \\ []) do
    server = TestServer.start(others, settings)
    on_exit(fn -> if TestServer.running?(server), do: TestServer.crash(server) end)
    server
  end

  defp call(server, function, args), do: TestServer.call(server, function, args)

  defp eventually(check, tries \\ 200) do
    cond do
      check.() ->
        true

      tries == 0 ->
        flunk("it did not happen in time")

      true ->
        Process.sleep(50)
        eventually(check, tries - 1)
    end
  end

  # Ama gets four chats on the first server. Esi joins on the second.
  defp ama_busy_esi_free(ctx) do
    page = call(ctx.first, :open_page, [ctx.ama])
    call(ctx.first, :new_chats, [ctx.owner, 4])
    eventually(fn -> call(ctx.first, :holders, [ctx.id]) == %{ctx.ama.id => 4} end)
    call(ctx.second, :open_page, [ctx.esi])
    both = Enum.sort([ctx.ama.id, ctx.esi.id])

    for server <- [ctx.first, ctx.second],
        do: eventually(fn -> call(server, :online, [ctx.id]) == both end)

    page
  end

  defp assert_moved_once(server, ctx) do
    {ama, esi} = {ctx.ama.id, ctx.esi.id}
    eventually(fn -> call(server, :holders, [ctx.id]) == %{esi => 4} end)

    assert call(server, :histories, [ctx.id]) ==
             List.duplicate(
               [
                 {1, :queued, nil},
                 {2, :assigned, ama},
                 {3, :handed_over, nil},
                 {4, :assigned, esi}
               ],
               4
             )
  end

  test "two servers see one deadline pass and move each chat once", ctx do
    page = ama_busy_esi_free(ctx)
    call(ctx.first, :close_page, [page])
    assert_moved_once(ctx.second, ctx)
  end

  test "when a server crashes, the other one takes over its chats", ctx do
    ama_busy_esi_free(ctx)
    TestServer.crash(ctx.first)
    assert_moved_once(ctx.second, ctx)
  end

  test "a page on another server keeps someone online", ctx do
    page = ama_busy_esi_free(ctx)
    call(ctx.second, :open_page, [ctx.ama])
    call(ctx.first, :close_page, [page])
    Process.sleep(1_500)
    assert call(ctx.second, :holders, [ctx.id]) == %{ctx.ama.id => 4}
  end

  @tag :alone
  test "a restart during the countdown gives everyone time to come back", ctx do
    page = call(ctx.first, :open_page, [ctx.ama])
    call(ctx.first, :new_chats, [ctx.owner, 4])
    eventually(fn -> call(ctx.first, :holders, [ctx.id]) == %{ctx.ama.id => 4} end)
    call(ctx.first, :close_page, [page])
    eventually(fn -> call(ctx.first, :deadline, [ctx.ama]) != nil end)
    saved = call(ctx.first, :deadline, [ctx.ama])
    TestServer.crash(ctx.first)
    Process.sleep(1_100)

    # The old deadline has passed, but nobody could have come back.
    server = start([], handover_ms: 4_000)
    call(server, :open_page, [ctx.esi])
    eventually(fn -> call(server, :deadline, [ctx.ama]) not in [nil, saved] end)
    assert call(server, :holders, [ctx.id]) == %{ctx.ama.id => 4}

    # This time nobody comes back before the new one.
    assert_moved_once(server, ctx)
  end
end
