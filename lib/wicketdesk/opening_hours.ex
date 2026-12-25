defmodule Wicketdesk.OpeningHours do
  @moduledoc """
  When a company is open, in its own time zone.

  Hours are stored as `%{"1" => ["09:00", "17:00"]}`, where 1 is Monday. A day
  that is missing is closed. Closing at 00:00 means the end of that day. With
  no hours at all, a company is always open.
  """

  alias Wicketdesk.Companies.Company

  @days 1..7

  def open?(company, now \\ DateTime.utc_now())
  def open?(%Company{hours: nil}, _now), do: true

  def open?(company, now),
    do:
      Enum.any?(spans(company, now), fn {from, to} ->
        not after?(from, now) and after?(to, now)
      end)

  @doc "When it next opens, or nil if it is open now."
  def next_opening(company, now \\ DateTime.utc_now()) do
    if not open?(company, now) do
      Enum.find_value(spans(company, now), fn {from, _to} -> if after?(from, now), do: from end)
    end
  end

  @doc "When it next opens or closes, or nil if it never does."
  def next_change(company, now \\ DateTime.utc_now())
  def next_change(%Company{hours: nil}, _now), do: nil

  def next_change(company, now) do
    company
    |> spans(now)
    |> Enum.flat_map(&Tuple.to_list/1)
    |> Enum.find(&after?(&1, now))
  end

  defp after?(time, now), do: DateTime.after?(time, now)

  # Today and the seven days after it, because today's opening may be over.
  defp spans(%Company{hours: hours, time_zone: zone}, now) do
    today = now |> DateTime.shift_zone!(zone) |> DateTime.to_date()

    for ahead <- 0..7,
        date = Date.add(today, ahead),
        [from, to] <- [hours[to_string(Date.day_of_week(date))]] do
      last = if to == "00:00", do: Date.add(date, 1), else: date
      {at(date, from, zone), at(last, to, zone)}
    end
  end

  defp at(date, time, zone) do
    case DateTime.new(date, Time.from_iso8601!(time <> ":00"), zone) do
      {:ok, time} -> time
      # The clocks go back, so this time comes twice.
      {:ambiguous, first, _second} -> first
      # The clocks go forward, so this time does not exist.
      {:gap, _before, after_gap} -> after_gap
    end
    |> DateTime.shift_zone!("Etc/UTC")
  end

  ## From a form

  @doc "Reads the days of a form. Returns `{:ok, hours}` or `{:error, message}`."
  def parse(days) when is_map(days) do
    Enum.reduce_while(@days, {:ok, %{}}, fn day, {:ok, hours} ->
      key = to_string(day)

      case days[key] do
        %{"open" => "true", "from" => from, "to" => to} ->
          if time?(from) and time?(to) and (to == "00:00" or from < to),
            do: {:cont, {:ok, Map.put(hours, key, [from, to])}},
            else: {:halt, {:error, "#{day_name(day)} must close after it opens"}}

        _ ->
          {:cont, {:ok, hours}}
      end
    end)
    |> case do
      {:ok, hours} when hours == %{} -> {:error, "Choose at least one day"}
      result -> result
    end
  end

  def parse(_days), do: {:error, "Choose at least one day"}

  defp time?(text), do: is_binary(text) and text =~ ~r/\A([01]\d|2[0-3]):[0-5]\d\z/

  def days, do: @days

  def day_name(day),
    do: Enum.at(~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday), day - 1)

  @doc "What the form suggests first."
  def usual, do: Map.new(1..5, &{to_string(&1), ["09:00", "17:00"]})
end
