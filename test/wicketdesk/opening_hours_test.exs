defmodule Wicketdesk.OpeningHoursTest do
  use ExUnit.Case, async: true

  alias Wicketdesk.Companies.Company
  alias Wicketdesk.OpeningHours

  @weekdays Map.new(1..5, &{to_string(&1), ["09:00", "17:00"]})

  defp company(hours, zone \\ "Europe/London"), do: %Company{hours: hours, time_zone: zone}

  # 4 January 2027 is a Monday, and London is on UTC in winter.
  test "open from the first minute until the last" do
    company = company(@weekdays)

    for {time, open?} <- [
          {~U[2027-01-04 08:59:59Z], false},
          {~U[2027-01-04 09:00:00Z], true},
          {~U[2027-01-04 16:59:59Z], true},
          {~U[2027-01-04 17:00:00Z], false},
          {~U[2027-01-09 12:00:00Z], false}
        ],
        do: assert({time, OpeningHours.open?(company, time)} == {time, open?})
  end

  test "the next opening skips closed days" do
    company = company(@weekdays)
    assert OpeningHours.next_opening(company, ~U[2027-01-04 10:00:00Z]) == nil

    assert OpeningHours.next_opening(company, ~U[2027-01-04 08:00:00Z]) ==
             ~U[2027-01-04 09:00:00Z]

    assert OpeningHours.next_opening(company, ~U[2027-01-08 18:00:00Z]) ==
             ~U[2027-01-11 09:00:00Z]
  end

  test "one short day a week is found again a week later" do
    company = company(%{"1" => ["09:00", "10:00"]})

    assert OpeningHours.next_opening(company, ~U[2027-01-04 11:00:00Z]) ==
             ~U[2027-01-11 09:00:00Z]
  end

  test "times follow the company's zone, also when the clocks change" do
    accra = company(@weekdays, "Africa/Accra")
    tokyo = company(@weekdays, "Asia/Tokyo")
    assert OpeningHours.open?(accra, ~U[2027-01-04 09:30:00Z])
    refute OpeningHours.open?(tokyo, ~U[2027-01-04 09:30:00Z])
    # Already Monday morning in Tokyo.
    assert OpeningHours.open?(tokyo, ~U[2027-01-04 00:30:00Z])

    # Clocks in London go forward on 28 March 2027. Nine o'clock is then 08:00.
    friday = ~U[2027-03-26 18:00:00Z]
    assert OpeningHours.next_opening(company(@weekdays), friday) == ~U[2027-03-29 08:00:00Z]

    # 01:30 does not exist that Sunday, so it opens when the clocks have moved.
    sunday = company(%{"7" => ["01:30", "05:00"]})
    assert OpeningHours.next_opening(sunday, ~U[2027-03-27 12:00:00Z]) == ~U[2027-03-28 01:00:00Z]
  end

  test "closing at 00:00 is the end of the day" do
    company = company(%{"1" => ["18:00", "00:00"]})
    assert OpeningHours.open?(company, ~U[2027-01-04 23:59:00Z])
    refute OpeningHours.open?(company, ~U[2027-01-05 00:00:00Z])
    assert OpeningHours.next_change(company, ~U[2027-01-04 20:00:00Z]) == ~U[2027-01-05 00:00:00Z]
  end

  test "without hours a company is always open" do
    now = DateTime.utc_now()
    assert OpeningHours.open?(company(nil), now)
    assert OpeningHours.next_opening(company(nil), now) == nil
    assert OpeningHours.next_change(company(nil), now) == nil
  end

  test "a form with mistakes is refused" do
    day = fn from, to -> %{"3" => %{"open" => "true", "from" => from, "to" => to}} end
    assert OpeningHours.parse(day.("09:00", "17:30")) == {:ok, %{"3" => ["09:00", "17:30"]}}
    assert {:ok, _} = OpeningHours.parse(day.("09:00", "00:00"))

    for {from, to} <- [{"17:00", "09:00"}, {"09:00", "09:00"}, {"25:00", "26:00"}, {"", "x"}],
        do: assert({:error, "Wednesday must" <> _} = OpeningHours.parse(day.(from, to)))

    for days <- [%{}, nil, %{"8" => %{"open" => "true"}}],
        do: assert({:error, "Choose" <> _} = OpeningHours.parse(days))
  end
end
