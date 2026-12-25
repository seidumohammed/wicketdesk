defmodule Wicketdesk.Repo.Migrations.ManagerArea do
  use Ecto.Migration

  def change do
    alter table(:chat_events) do
      # The newest message at the time of the move. Reports use it to say
      # which messages belong to which visit, without comparing clocks.
      add :seq, :integer, null: false, default: 0
      add :while_closed, :boolean, null: false, default: false
    end

    execute """
            UPDATE chat_events AS e
            SET seq = coalesce(
              (SELECT max(m.seq) FROM messages AS m
               WHERE m.chat_id = e.chat_id AND m.inserted_at <= e.inserted_at), 0)
            """,
            ""

    create index(:chat_events, [:company_id, :inserted_at])
    drop index(:chat_events, [:company_id])

    # What a customer thought, one for each time their chat was closed.
    create table(:chat_ratings) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false

      add :chat_id,
          references(:chats, with: [company_id: :company_id], on_delete: :delete_all),
          null: false

      add :version, :integer, null: false
      # Who closed the chat.
      add :user_id, references(:users, with: [company_id: :company_id])
      add :good, :boolean, null: false
      add :comment, :string, size: 500

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:chat_ratings, [:chat_id, :version])
    create index(:chat_ratings, [:company_id])
    create index(:chat_ratings, [:user_id])

    # What staff did, apart from moving chats.
    create table(:staff_actions) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false
      add :user_id, references(:users, with: [company_id: :company_id]), null: false
      add :target_id, references(:users, with: [company_id: :company_id])
      add :kind, :string, null: false
      add :detail, :string

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:staff_actions, [:company_id, :inserted_at])
    create index(:staff_actions, [:user_id])
    create index(:staff_actions, [:target_id])
  end
end
