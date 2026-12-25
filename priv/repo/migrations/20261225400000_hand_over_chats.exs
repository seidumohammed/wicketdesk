defmodule Wicketdesk.Repo.Migrations.HandOverChats do
  use Ecto.Migration

  def up do
    alter table(:users) do
      # When the chats of someone who disconnected go to somebody else.
      add :away_deadline, :utc_datetime_usec
    end

    drop constraint(:chat_events, :known_kind)

    create constraint(:chat_events, :known_kind,
             check: "kind IN ('queued', 'assigned', 'taken', 'released', 'handed_over', 'closed')"
           )
  end

  def down do
    execute "UPDATE chat_events SET kind = 'released' WHERE kind = 'handed_over'"
    drop constraint(:chat_events, :known_kind)

    create constraint(:chat_events, :known_kind,
             check: "kind IN ('queued', 'assigned', 'taken', 'released', 'closed')"
           )

    alter table(:users) do
      remove :away_deadline
    end
  end
end
