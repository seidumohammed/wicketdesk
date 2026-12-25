defmodule WicketdeskWeb.Clock do
  @moduledoc "Times for staff, in their company's time zone."

  @doc "The time if it is today, and the date too if it is not."
  def clock(time, company) do
    time = DateTime.shift_zone!(time, company.time_zone)

    if DateTime.to_date(time) == today(company),
      do: Calendar.strftime(time, "%H:%M"),
      else: Calendar.strftime(time, "%-d %b, %H:%M")
  end

  @doc "A time in the coming week, such as `Monday 09:00`."
  def soon(time, company) do
    time = DateTime.shift_zone!(time, company.time_zone)

    if DateTime.to_date(time) == today(company),
      do: Calendar.strftime(time, "%H:%M"),
      else: Calendar.strftime(time, "%A %H:%M")
  end

  defp today(company), do: company.time_zone |> DateTime.now!() |> DateTime.to_date()
end
