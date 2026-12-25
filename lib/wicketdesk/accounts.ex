defmodule Wicketdesk.Accounts do
  @moduledoc "Signing in, sessions and passwords."

  import Ecto.Query

  alias Wicketdesk.Accounts.{Session, User}
  alias Wicketdesk.{Repo, Token}

  @session_days 7

  def session_days, do: @session_days

  @doc """
  Finds an active person by email and password.

  Returns nil for a wrong password, an unknown email and a turned-off
  account, so the sign-in page can give the same answer to all three.
  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)

    if User.valid_password?(user, password) and is_nil(user.deactivated_at), do: user
  end

  @doc "Starts a session and returns its private token."
  def create_session(%User{id: user_id}) do
    {token, token_hash} = Token.new()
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
      changeset = User.password_changeset(user, attrs)

      Repo.transact(fn ->
        with {:ok, user} <- Repo.update(changeset) do
          {:ok, {user, delete_all_sessions(user.id)}}
        end
      end)
    else
      {:error,
       user
       |> change_password(attrs)
       |> Ecto.Changeset.add_error(:current_password, "is not correct")}
    end
  end
end
