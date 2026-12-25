defmodule Wicketdesk.LimitsTest do
  use ExUnit.Case, async: false

  import Wicketdesk.LimitHelpers

  alias Wicketdesk.Limits

  test "allows the set number, separately for each person" do
    set_limit(:demo, {2, 86_400})
    [one, two] = [make_ref(), make_ref()]

    assert :ok = Limits.hit(:demo, one)
    assert :ok = Limits.hit(:demo, one)
    assert {:error, {:too_many, seconds}} = Limits.hit(:demo, one)
    assert seconds in 1..86_400
    assert :ok = Limits.hit(:demo, two)

    Limits.clear(:demo, one)
    assert :ok = Limits.hit(:demo, one)
  end

  test "attempts at the same moment cannot slip past" do
    set_limit(:demo, {5_000, 86_400})
    who = make_ref()

    # Everyone waits for the signal, then keeps going long enough to overlap.
    tasks =
      for _ <- 1..20 do
        Task.async(fn ->
          receive do: (:go -> :ok)
          Enum.count(1..1_000, fn _ -> Limits.hit(:demo, who) == :ok end)
        end)
      end

    Enum.each(tasks, &send(&1.pid, :go))
    assert tasks |> Task.await_many() |> Enum.sum() == 5_000
  end

  test "opens again when the time has passed, and old counts are deleted" do
    set_limit(:demo, {1, 1})
    who = make_ref()
    # Two at once could fall on either side of a second, so try until refused.
    assert Enum.any?(1..5, fn _ -> Limits.hit(:demo, who) != :ok end)

    Process.sleep(1_100)
    assert :ok = Limits.hit(:demo, who)

    Process.sleep(1_100)
    send(Limits, :clean)
    :sys.get_state(Limits)
    assert :ets.match(Limits, {{:demo, who, :_}, :_, :_}) == []
  end
end
