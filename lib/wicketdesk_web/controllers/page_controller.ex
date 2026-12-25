defmodule WicketdeskWeb.PageController do
  use WicketdeskWeb, :controller

  def home(conn, _params) do
    render(conn, :home,
      registration_open?: Application.fetch_env!(:wicketdesk, :registration_open)
    )
  end

  def privacy(conn, _params) do
    conn
    |> assign(:page_title, "Privacy")
    |> render(:privacy,
      session_days: Wicketdesk.Accounts.session_days(),
      email?: Wicketdesk.Mailer.on?(),
      contact: Application.fetch_env!(:wicketdesk, :contact_email)
    )
  end

  # For the host. It does not touch the database, which may be asleep.
  def health(conn, _params), do: text(conn, "ok")
end
