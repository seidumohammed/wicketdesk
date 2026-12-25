defmodule Wicketdesk.Repo.Migrations.CreateChatsAndMessages do
  use Ecto.Migration

  def change do
    # The public part of a company's chat address. It is not a secret.
    alter table(:companies) do
      add :chat_key, :uuid, null: false, default: fragment("gen_random_uuid()")
    end

    create unique_index(:companies, [:chat_key])

    create table(:chats) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :customer_name, :string
      add :last_seq, :integer, null: false, default: 0
      add :last_message_at, :utc_datetime_usec
      add :waiting_since, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:chats, [:company_id, :token_hash])
    create index(:chats, [:company_id, :last_message_at])

    # Lets messages point at a chat and its company together.
    create unique_index(:chats, [:company_id, :id])

    create table(:messages) do
      add :company_id, references(:companies, on_delete: :delete_all), null: false

      add :chat_id,
          references(:chats, with: [company_id: :company_id], on_delete: :delete_all),
          null: false

      add :user_id, references(:users, with: [company_id: :company_id])
      add :sender, :string, null: false
      add :seq, :integer, null: false
      add :client_id, :uuid, null: false
      add :body, :text, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:messages, [:chat_id, :seq])
    create unique_index(:messages, [:chat_id, :client_id])
    create index(:messages, [:company_id])
    create index(:messages, [:user_id])

    create constraint(:messages, :known_sender,
             check:
               "(sender = 'customer' AND user_id IS NULL) OR (sender = 'staff' AND user_id IS NOT NULL)"
           )

    create constraint(:messages, :body_size, check: "char_length(body) BETWEEN 1 AND 2000")
    create constraint(:messages, :seq_from_one, check: "seq > 0")
  end
end
