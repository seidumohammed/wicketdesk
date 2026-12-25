defmodule Wicketdesk.Repo.Migrations.ShareOutChats do
  use Ecto.Migration

  def change do
    alter table(:companies) do
      add :chat_limit, :integer, null: false, default: 4
    end

    create constraint(:companies, :sensible_chat_limit, check: "chat_limit BETWEEN 1 AND 20")

    alter table(:users) do
      add :accepting_chats, :boolean, null: false, default: true
      add :last_assigned_at, :utc_datetime_usec
    end

    alter table(:chats) do
      add :status, :string, null: false, default: "queued"
      add :version, :integer, null: false, default: 0
      add :queued_at, :utc_datetime_usec
      add :agent_id, references(:users, with: [company_id: :company_id])
    end

    # Chats from before this change. The next message brings a closed one back.
    execute """
            UPDATE chats
            SET version = 1,
                status = CASE WHEN waiting_since IS NULL THEN 'closed' ELSE 'queued' END,
                queued_at = waiting_since
            """,
            ""

    # The database itself refuses a chat that is waiting and held at once.
    create constraint(:chats, :status_fits,
             check: """
             (status = 'queued' AND agent_id IS NULL AND queued_at IS NOT NULL) OR
             (status = 'assigned' AND agent_id IS NOT NULL AND queued_at IS NOT NULL) OR
             (status = 'closed' AND agent_id IS NULL AND queued_at IS NULL)
             """
           )

    create index(:chats, [:company_id, :queued_at], where: "status = 'queued'")
    create index(:chats, [:agent_id], where: "status = 'assigned'")

    create table(:chat_events) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false

      add :chat_id,
          references(:chats, with: [company_id: :company_id], on_delete: :delete_all),
          null: false

      add :version, :integer, null: false
      add :kind, :string, null: false
      add :agent_id, references(:users, with: [company_id: :company_id])
      add :by_id, references(:users, with: [company_id: :company_id])

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # Each move of a chat has its own number, so it can be recorded only once.
    create unique_index(:chat_events, [:chat_id, :version])
    create index(:chat_events, [:company_id])
    create index(:chat_events, [:agent_id])
    create index(:chat_events, [:by_id])

    create constraint(:chat_events, :known_kind,
             check: "kind IN ('queued', 'assigned', 'taken', 'released', 'closed')"
           )
  end
end
