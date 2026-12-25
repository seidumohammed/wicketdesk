defmodule Wicketdesk.Companies.Invitation do
  @moduledoc "A private link that lets one person join one company."
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Accounts.{Roles, User}

  schema "invitations" do
    field :email, :string
    field :role, Ecto.Enum, values: Roles.all(), default: :agent
    field :token_hash, :binary, redact: true
    field :expires_at, :utc_datetime
    field :accepted_at, :utc_datetime
    field :cancelled_at, :utc_datetime
    belongs_to :company, Wicketdesk.Companies.Company
    belongs_to :invited_by, User

    timestamps(type: :utc_datetime)
  end

  def changeset(invitation, attrs, allowed_roles) do
    invitation
    |> cast(attrs, [:email, :role])
    |> User.validate_email()
    |> validate_required([:role])
    |> validate_role(allowed_roles)
  end

  # `validate_inclusion` looks only at values that changed. "Agent" is the
  # default, so it would never be checked and an agent could invite agents.
  defp validate_role(changeset, allowed_roles) do
    if get_field(changeset, :role) in [nil | allowed_roles],
      do: changeset,
      else: add_error(changeset, :role, "is not one you can invite")
  end
end
