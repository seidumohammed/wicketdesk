defmodule Wicketdesk.Repo.Migrations.DailyTools do
  use Ecto.Migration

  # "simple" keeps words as they are, so search works in any language.
  @words "ALWAYS AS (to_tsvector('simple', body)) STORED"

  def up do
    alter table(:companies) do
      # Day of the week to opening and closing time. NULL means always open.
      add :hours, :map
      add :closed_message, :string, size: 300
    end

    alter table(:chats) do
      add :tags, {:array, :string}, null: false, default: []
      add :customer_contact, :string, size: 160
    end

    # Notes have their own table. The query for a customer's messages cannot
    # return one by mistake, because it never looks here.
    create table(:chat_notes) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false

      add :chat_id,
          references(:chats, with: [company_id: :company_id], on_delete: :delete_all),
          null: false

      add :user_id, references(:users, with: [company_id: :company_id]), null: false
      # The number of the message it was written under.
      add :after_seq, :integer, null: false
      add :client_id, :uuid, null: false
      add :body, :text, null: false
      add :words, :tsvector, generated: @words

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:chat_notes, [:chat_id, :client_id])
    create index(:chat_notes, [:chat_id, :after_seq])
    create index(:chat_notes, [:company_id])
    create index(:chat_notes, [:user_id])
    create index(:chat_notes, [:words], using: :gin)
    create constraint(:chat_notes, :body_size, check: "char_length(body) BETWEEN 1 AND 2000")

    create table(:saved_replies) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :body, :text, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:saved_replies, [:company_id, "lower(name)"],
             name: :saved_replies_company_id_name_index
           )

    alter table(:messages) do
      add :words, :tsvector, generated: @words
    end

    create index(:messages, [:words], using: :gin)
    create index(:chats, [:tags], using: :gin)

    drop constraint(:chat_events, :known_kind)

    create constraint(:chat_events, :known_kind,
             check:
               "kind IN ('queued', 'assigned', 'taken', 'passed', 'released', 'handed_over', 'closed')"
           )
  end

  def down do
    execute "UPDATE chat_events SET kind = 'taken' WHERE kind = 'passed'"
    drop constraint(:chat_events, :known_kind)

    create constraint(:chat_events, :known_kind,
             check: "kind IN ('queued', 'assigned', 'taken', 'released', 'handed_over', 'closed')"
           )

    alter table(:messages), do: remove(:words)
    drop table(:saved_replies)
    drop table(:chat_notes)
    alter table(:chats), do: remove(:tags)
    alter table(:chats), do: remove(:customer_contact)
    alter table(:companies), do: remove(:hours)
    alter table(:companies), do: remove(:closed_message)
  end
end
