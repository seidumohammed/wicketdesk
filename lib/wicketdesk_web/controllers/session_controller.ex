defmodule WicketdeskWeb.SessionController do
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Accounts, Demo, Limits}
  alias WicketdeskWeb.{Auth, ClientAddress}

  def new(conn, _params), do: show(conn, %{})

  def create(conn, %{"user" => %{"email" => email, "password" => password}})
      when is_binary(email) and is_binary(password) do
    address = ClientAddress.get(conn)
    # Counted with the address, so a stranger cannot lock someone else out.
    person = {String.downcase(String.trim(email)), address}

    # Checked before the password, which is slow to check on purpose.
    with :ok <- Limits.hit(:sign_in_address, address),
         :ok <- Limits.hit(:sign_in, person),
         %{} = user <- Accounts.get_user_by_email_and_password(email, password) do
      Limits.clear(:sign_in, person)
      Auth.sign_in(conn, user)
    else
      # One answer for every reason, so this page does not reveal who has an
      # account.
      nil ->
        conn
        |> put_flash(:error, "The email or password is not right.")
        |> show(%{"email" => email})

      {:error, {:too_many, seconds}} ->
        conn
        |> put_status(:too_many_requests)
        |> put_flash(:error, "Too many tries. Wait #{Limits.in_words(seconds)}, then try again.")
        |> show(%{"email" => email})
    end
  end

  def create(conn, _params), do: show(conn, %{})

  # Leaving a demo deletes it at once, which frees its place.
  def delete(conn, _params) do
    scope = conn.assigns.current_scope
    conn = Auth.sign_out(conn)

    if scope && Demo.demo?(scope.company), do: Demo.remove(scope.company.id)
    conn
  end

  defp show(conn, values) do
    conn
    |> assign(:page_title, "Sign in")
    |> render(:new, form: Phoenix.Component.to_form(values, as: "user"))
  end
end
