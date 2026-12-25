defmodule Wicketdesk.LocalTime do
  @moduledoc "Turns a day and a time on the wall into an exact moment."

  def today(zone), do: zone |> DateTime.now!() |> DateTime.to_date()

  @doc "The moment in UTC when a clock in `zone` shows this."
  def at(%Date{} = date, %Time{} = time, zone) do
    case DateTime.new(date, time, zone) do
      {:ok, time} -> time
      # The clocks go back, so this time comes twice.
      {:ambiguous, first, _second} -> first
      # The clocks go forward, so this time does not exist.
      {:gap, _before, after_gap} -> after_gap
    end
    |> DateTime.shift_zone!("Etc/UTC")
  end
end
