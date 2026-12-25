defmodule Wicketdesk.Repo.Migrations.PasswordResets do
  use Ecto.Migration

  def change do
    create table(:password_resets) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:password_resets, [:token_hash])
    create index(:password_resets, [:user_id])
  end
end
