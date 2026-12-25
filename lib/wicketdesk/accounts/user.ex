defmodule Wicketdesk.Accounts.User do
  @moduledoc "A member of staff. Each person belongs to exactly one company."
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Accounts.Roles
  alias Wicketdesk.Chats.Message
  alias Wicketdesk.Password

  schema "users" do
    field :name, :string
    field :email, :string
    field :role, Ecto.Enum, values: Roles.all()
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :deactivated_at, :utc_datetime
    field :accepting_chats, :boolean, default: true
    field :last_assigned_at, :utc_datetime_usec
    # Set while someone with chats is offline. See `Wicketdesk.Assignments`.
    field :away_deadline, :utc_datetime_usec
    belongs_to :company, Wicketdesk.Companies.Company

    timestamps(type: :utc_datetime)
  end

  @doc "The part of a name that customers see."
  def first_name(%__MODULE__{name: name}), do: name |> String.split() |> hd()

  @doc """
  Checks a new person's name, email and password.

  Company and role are never read from the form. The caller sets them.
  """
  def registration_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:name, :email])
    |> update_change(:name, &Message.clean/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 80)
    |> validate_email()
    |> unique_constraint(:email, message: "already has an account")
    |> password_changeset(attrs, opts)
  end

  @doc "Shared with invitations, so both accept the same addresses."
  def validate_email(changeset) do
    changeset
    |> update_change(:email, &Message.clean/1)
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
      message: "must have the @ sign and no spaces"
    )
    |> validate_length(:email, max: 160)
  end

  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    |> maybe_hash_password(opts)
  end

  # Hashing is slow on purpose, so forms that only show errors skip it.
  defp maybe_hash_password(changeset, opts) do
    password = get_change(changeset, :password)

    if Keyword.get(opts, :hash_password, true) && password && changeset.valid? do
      changeset
      |> put_change(:hashed_password, Password.hash(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Checks a password.

  With no user it does the same amount of work, so the time taken does not
  reveal whether an email address has an account.
  """
  def valid_password?(%__MODULE__{hashed_password: hash}, password)
      when is_binary(hash) and byte_size(password) > 0 do
    Password.valid?(password, hash)
  end

  def valid_password?(_user, _password) do
    Password.pretend_to_check()
  end
end
