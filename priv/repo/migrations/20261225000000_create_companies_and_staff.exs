defmodule Wicketdesk.Repo.Migrations.CreateCompaniesAndStaff do
  use Ecto.Migration

  def change do
    execute "CREATE EXTENSION IF NOT EXISTS citext", ""

    create table(:companies) do
      add :name, :string, null: false
      add :time_zone, :string, null: false, default: "Etc/UTC"

      timestamps(type: :utc_datetime)
    end

    create table(:users) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :email, :citext, null: false
      add :role, :string, null: false
      add :hashed_password, :string, null: false
      add :deactivated_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])
    create constraint(:users, :known_role, check: "role IN ('owner', 'manager', 'agent')")

    # Lets other tables point at a person and their company together, so the
    # database itself refuses a record that mixes two companies.
    create unique_index(:users, [:company_id, :id])

    create table(:sessions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:sessions, [:user_id])
    create unique_index(:sessions, [:token_hash])

    create table(:invitations) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false

      add :invited_by_id,
          references(:users, with: [company_id: :company_id], on_delete: :delete_all),
          null: false

      add :email, :citext, null: false
      add :role, :string, null: false
      add :token_hash, :binary, null: false
      add :expires_at, :utc_datetime, null: false
      add :accepted_at, :utc_datetime
      add :cancelled_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:invitations, [:token_hash])
    create index(:invitations, [:invited_by_id])

    create constraint(:invitations, :known_role, check: "role IN ('owner', 'manager', 'agent')")

    # One open invitation for each email address in a company.
    create unique_index(:invitations, [:company_id, :email],
             where: "accepted_at IS NULL AND cancelled_at IS NULL",
             name: :invitations_one_open_per_email
           )
  end
end
