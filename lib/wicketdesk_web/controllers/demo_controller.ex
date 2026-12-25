defmodule WicketdeskWeb.DemoController do
  @moduledoc "Starts a private demo, and shows the made-up shop inside it."
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Demo, Limits}
  alias WicketdeskWeb.{Auth, ClientAddress}

  def create(conn, _params) do
    with :ok <- Limits.hit(:demo, ClientAddress.get(conn)),
         {:ok, owner} <- Demo.start() do
      Auth.sign_in(conn, owner, ~p"/demo")
    else
      {:error, :full} ->
        go_back(conn, "Every demo is in use. One will be free within the hour.")

      {:error, {:too_many, seconds}} ->
        go_back(conn, "You have started several demos. Try again in #{Limits.in_words(seconds)}.")
    end
  end

  def shop(conn, _params) do
    if Demo.demo?(conn.assigns.current_scope.company),
      do: conn |> put_root_layout(false) |> render(:shop),
      else: redirect(conn, to: ~p"/inbox")
  end

  defp go_back(conn, message), do: conn |> put_flash(:error, message) |> redirect(to: ~p"/")
end
