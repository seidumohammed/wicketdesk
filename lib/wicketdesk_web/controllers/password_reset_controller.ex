defmodule WicketdeskWeb.PasswordResetController do
  @moduledoc """
  A way back in after a forgotten password.

  Like an invitation, the token is a query parameter, which Phoenix hides in
  its logs. Opening the link changes nothing, because email programs often
  open links by themselves.
  """
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Accounts, Limits, Mailer}
  alias Wicketdesk.Accounts.User
  alias WicketdeskWeb.ClientAddress

  def new(conn, _params), do: ask(conn)

  def create(conn, %{"user" => %{"email" => email}}) when is_binary(email) do
    with true <- Mailer.on?(),
         :ok <- Limits.hit(:reset_address, ClientAddress.get(conn)) do
      # Too many for one person gives the same page. Their earlier emails still
      # work, and a stranger learns nothing.
      if Limits.hit(:reset, String.downcase(String.trim(email))) == :ok,
        do: Accounts.send_password_reset(email, &url(~p"/new-password?#{[token: &1]}"))

      conn |> assign(:page_title, "Check your email") |> render(:sent)
    else
      false ->
        ask(conn)

      {:error, {:too_many, seconds}} ->
        conn
        |> put_status(:too_many_requests)
        |> put_flash(:error, "Too many tries. Wait #{Limits.in_words(seconds)}, then try again.")
        |> ask()
    end
  end

  def create(conn, _params), do: ask(conn)

  def edit(conn, params) do
    if user = Accounts.get_user_by_reset_token(params["token"]),
      do: choose(conn, user, params["token"], Accounts.change_password(user)),
      else: gone(conn)
  end

  def update(conn, %{"token" => token, "user" => %{} = attrs}) when is_binary(token) do
    case Accounts.reset_password(token, Map.take(attrs, ["password"])) do
      {:ok, {_user, ended_sessions}} ->
        Accounts.disconnect_live(ended_sessions)

        conn
        |> put_flash(:info, "Your password is changed. Sign in with the new one.")
        |> redirect(to: ~p"/sign-in")

      {:error, :not_found} ->
        gone(conn)

      {:error, %Ecto.Changeset{data: %User{} = user} = changeset} ->
        choose(conn, user, token, %{changeset | action: :update})
    end
  end

  def update(conn, _params), do: gone(conn)

  defp ask(conn) do
    conn
    |> assign(:page_title, "Forgot your password?")
    |> render(:new, on?: Mailer.on?(), form: Phoenix.Component.to_form(%{}, as: "user"))
  end

  defp choose(conn, user, token, changeset) do
    conn
    |> assign(:page_title, "Choose a new password")
    |> render(:edit,
      user: user,
      token: token,
      form: Phoenix.Component.to_form(changeset, as: "user")
    )
  end

  defp gone(conn) do
    conn |> put_status(:not_found) |> assign(:page_title, "Link not found") |> render(:gone)
  end
end
