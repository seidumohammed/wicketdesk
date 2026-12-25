defmodule WicketdeskWeb.ReportController do
  @moduledoc """
  The download of visits as a file.

  It has no message text and no email or phone number, because files are
  copied and sent on more easily than pages.
  """
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Activity, CSV, Limits, Reports}

  @headings [
    "Chat",
    "Customer",
    "Tags",
    "Started",
    "Company closed",
    "Minutes in queue",
    "Minutes to first reply",
    "First reply by",
    "Closed",
    "Closed by",
    "Messages",
    "Rating",
    "Comment"
  ]

  def chats(conn, params) do
    scope = conn.assigns.current_scope

    case Limits.hit(:download, scope.user.id) do
      :ok ->
        send_chats(conn, scope, params)

      {:error, {:too_many, seconds}} ->
        conn
        |> put_flash(:error, "Too many downloads. Wait #{Limits.in_words(seconds)}.")
        |> redirect(to: ~p"/reports")
    end
  end

  defp send_chats(conn, scope, params) do
    period = Reports.period(scope, params)
    rows = scope |> Reports.visits(period) |> Enum.map(&row(&1, scope.company.time_zone))
    Activity.record!(scope.user, :downloaded_report, detail: "#{period.from} to #{period.to}")

    conn
    |> put_resp_header("cache-control", "no-store")
    |> send_download({:binary, CSV.encode([@headings | rows])},
      filename: "chats-#{period.from}-to-#{period.to}.csv",
      content_type: "text/csv"
    )
  end

  defp row(visit, zone) do
    [
      visit.chat_id,
      visit.customer_name,
      Enum.join(visit.tags, "; "),
      time(visit.started_at, zone),
      if(visit.while_closed, do: "yes", else: "no"),
      minutes(visit.given_after),
      minutes(visit.replied_after),
      visit.replied_by,
      time(visit.closed_at, zone),
      visit.closed_by,
      visit.messages,
      rating(visit.good),
      visit.comment
    ]
  end

  # A form that spreadsheets read as a date.
  defp time(nil, _zone), do: nil

  defp time(time, zone),
    do: time |> DateTime.shift_zone!(zone) |> Calendar.strftime("%Y-%m-%d %H:%M")

  defp minutes(nil), do: nil
  defp minutes(seconds), do: Float.round(seconds / 60, 2)

  defp rating(nil), do: nil
  defp rating(true), do: "good"
  defp rating(false), do: "not good"
end
