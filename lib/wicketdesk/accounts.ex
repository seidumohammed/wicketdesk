defmodule Wicketdesk.Accounts do
  @moduledoc "Signing in, sessions and passwords."

  import Ecto.Query

  alias Wicketdesk.Accounts.{PasswordReset, Session, User}
  alias Wicketdesk.Chats.Message
  alias Wicketdesk.{Mailer, Repo, Token}

  @session_days 7
  @reset_hours 1

  def session_days, do: @session_days

  @doc """
  Finds an active person by email and password.

  Returns nil for a wrong password, an unknown email and a turned-off
  account, so the sign-in page can give the same answer to all three.
  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = find_by_email(email)

    if User.valid_password?(user, password) and is_nil(user.deactivated_at), do: user
  end

  # Without anything PostgreSQL cannot store, which nobody's address has.
  defp find_by_email(email) do
    if email = Message.clean(email), do: Repo.get_by(User, email: email)
  end

  @doc "Starts a session and returns its private token."
  def create_session(%User{id: user_id}) do
    {token, token_hash} = Token.new()
    # A good moment to forget sign-ins that ended, everyone's included.
    Repo.delete_all(from s in Session, where: s.inserted_at <= ago(@session_days, "day"))
    Repo.insert!(%Session{user_id: user_id, token_hash: token_hash})
    token
  end

  @doc "Finds the active person for a session token, with their company."
  def get_user_by_session_token(token) when is_binary(token) do
    Repo.one(
      from s in Session,
        join: u in assoc(s, :user),
        join: c in assoc(u, :company),
        where: s.token_hash == ^Token.fingerprint(token),
        where: s.inserted_at > ago(@session_days, "day"),
        where: is_nil(u.deactivated_at),
        select: %{u | company: c}
    )
  end

  def delete_session(token) when is_binary(token) do
    Repo.delete_all(from s in Session, where: s.token_hash == ^Token.fingerprint(token))
    :ok
  end

  @doc """
  Deletes every session for a user and returns their fingerprints.

  Call `disconnect_live/1` with the result after the transaction commits.
  """
  def delete_all_sessions(user_id) do
    {_count, hashes} =
      Repo.delete_all(from s in Session, where: s.user_id == ^user_id, select: s.token_hash)

    hashes
  end

  def list_session_hashes(user_id) do
    Repo.all(from s in Session, where: s.user_id == ^user_id, select: s.token_hash)
  end

  @doc "The channel that every live page opened from one session listens to."
  def live_socket_id(token_hash) do
    "sessions:" <> Base.url_encode64(token_hash, padding: false)
  end

  @doc """
  Drops the live connections of these sessions.

  Browsers reconnect at once. That reads the account again, so a changed
  role applies immediately and a turned-off account is sent to sign in.
  """
  def disconnect_live(token_hashes) do
    for hash <- token_hashes do
      Phoenix.PubSub.broadcast(
        Wicketdesk.PubSub,
        live_socket_id(hash),
        %Phoenix.Socket.Broadcast{topic: live_socket_id(hash), event: "disconnect", payload: %{}}
      )
    end

    :ok
  end

  def change_password(user, attrs \\ %{}) do
    User.password_changeset(user, attrs, hash_password: false)
  end

  @doc """
  Changes a password after checking the current one.

  Signs out every browser. Returns the ended sessions for `disconnect_live/1`.
  """
  def update_password(%User{} = user, current_password, attrs) do
    if User.valid_password?(user, current_password || "") do
      # Hashed here, before the transaction starts.
      save_password(User.password_changeset(user, attrs))
    else
      {:error,
       user
       |> change_password(attrs)
       |> Ecto.Changeset.add_error(:current_password, "is not correct")}
    end
  end

  # Ends every session and every link for a forgotten password.
  defp save_password(changeset, allowed \\ fn -> :ok end) do
    result =
      Repo.transact(fn ->
        with :ok <- allowed.(),
             {:ok, user} <- Repo.update(changeset) do
          Repo.delete_all(from r in PasswordReset, where: r.user_id == ^user.id)
          {:ok, {user, delete_all_sessions(user.id)}}
        end
      end)

    with {:ok, {user, _sessions}} <- result, do: tell_about_new_password(user)
    result
  end

  # If someone else did it, this is how the owner of the account finds out.
  defp tell_about_new_password(user) do
    if Mailer.on?() do
      Mailer.send_later(fn ->
        %{
          to: user.email,
          subject: "Your Wicketdesk password was changed",
          text: """
          Hello #{User.first_name(user)},

          The password of your Wicketdesk account was just changed, and every browser was signed out.

          If this was not you, choose "Forgot your password?" on the sign-in page now, and tell an owner of your company.
          """
        }
      end)
    end
  end

  ## Forgotten passwords

  def reset_hours, do: @reset_hours

  @doc """
  Emails a link for a new password, if this address has an active account.

  `link` makes the address of the page from a token. Everything happens in
  the background, so neither the answer nor the time it takes shows whether
  there is an account. Earlier links keep working until they run out.
  Otherwise a stranger could cancel a link by asking for another.
  """
  def send_password_reset(email, link) when is_binary(email) and is_function(link, 1) do
    Mailer.send_later(fn ->
      user = find_by_email(email)

      if user && is_nil(user.deactivated_at) do
        {token, token_hash} = Token.new()

        Repo.delete_all(
          from r in PasswordReset, where: r.inserted_at <= ago(@reset_hours, "hour")
        )

        Repo.insert!(%PasswordReset{user_id: user.id, token_hash: token_hash})
        reset_email(user, link.(token))
      end
    end)
  end

  defp reset_email(user, address) do
    %{
      to: user.email,
      subject: "Choose a new Wicketdesk password",
      text: """
      Hello #{User.first_name(user)},

      Someone asked for a new password for your Wicketdesk account. Open this link to choose one:

      #{address}

      It works once, for one hour. If you did not ask for it, ignore this email. Your password has not changed.
      """
    }
  end

  @doc "Finds the active person a link belongs to, or nil."
  def get_user_by_reset_token(token) when is_binary(token),
    do: token |> usable_reset() |> Repo.one()

  def get_user_by_reset_token(_token), do: nil

  defp usable_reset(token) do
    from u in User,
      join: r in PasswordReset,
      on: r.user_id == u.id,
      where: r.token_hash == ^Token.fingerprint(token),
      where: r.inserted_at > ago(@reset_hours, "hour"),
      where: is_nil(u.deactivated_at)
  end

  @doc """
  Sets a new password from a link and uses the link up.

  Returns the ended sessions for `disconnect_live/1`, or `{:error, :not_found}`.
  """
  def reset_password(token, attrs) when is_binary(token) do
    with %User{} = user <- get_user_by_reset_token(token) || {:error, :not_found} do
      # Two people may use one link at the same moment. Only one can delete it.
      use_up = fn ->
        case Repo.delete_all(
               from r in PasswordReset, where: r.token_hash == ^Token.fingerprint(token)
             ) do
          {1, _} -> :ok
          {0, _} -> {:error, :not_found}
        end
      end

      save_password(User.password_changeset(user, attrs), use_up)
    end
  end
end
