defmodule Wicketdesk.LimitsTest do
  use ExUnit.Case, async: false

  import Wicketdesk.LimitHelpers

  alias Wicketdesk.Limits

  test "allows the set number, separately for each person" do
    set_limit(:register, {2, 86_400})
    [one, two] = [make_ref(), make_ref()]

    assert :ok = Limits.hit(:register, one)
    assert :ok = Limits.hit(:register, one)
    assert {:error, {:too_many, seconds}} = Limits.hit(:register, one)
    assert seconds in 1..86_400
    assert :ok = Limits.hit(:register, two)

    Limits.clear(:register, one)
    assert :ok = Limits.hit(:register, one)
  end

  test "attempts at the same moment cannot slip past" do
    set_limit(:register, {5_000, 86_400})
    who = make_ref()

    # Everyone waits for the signal, then keeps going long enough to overlap.
    tasks =
      for _ <- 1..20 do
        Task.async(fn ->
          receive do: (:go -> :ok)
          Enum.count(1..1_000, fn _ -> Limits.hit(:register, who) == :ok end)
        end)
      end

    Enum.each(tasks, &send(&1.pid, :go))
    # A busy computer may need a while. Only the count matters here.
    assert tasks |> Task.await_many(30_000) |> Enum.sum() == 5_000
  end

  test "opens again when the time has passed, and old counts are deleted" do
    set_limit(:register, {1, 1})
    who = make_ref()
    # Two at once could fall on either side of a second, so try until refused.
    assert Enum.any?(1..5, fn _ -> Limits.hit(:register, who) != :ok end)

    Process.sleep(1_100)
    assert :ok = Limits.hit(:register, who)

    Process.sleep(1_100)
    send(Limits, :clean)
    :sys.get_state(Limits)
    assert :ets.match(Limits, {{:register, who, :_}, :_, :_}) == []
  end
end
