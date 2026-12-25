defmodule WicketdeskWeb.PageController do
  use WicketdeskWeb, :controller

  def home(conn, _params) do
    render(conn, :home,
      registration_open?: Application.fetch_env!(:wicketdesk, :registration_open)
    )
  end

  # For the host. It does not touch the database, which may be asleep.
  def health(conn, _params), do: text(conn, "ok")
end
