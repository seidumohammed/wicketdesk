defmodule Wicketdesk.Repo.Migrations.RemoveDemos do
  use Ecto.Migration

  # The demo was a made-up company for one visitor, deleted after an hour.
  # Any that are left go now. A real company never had an end time.
  def up do
    execute "DELETE FROM companies WHERE demo_ends_at IS NOT NULL"

    alter table(:companies) do
      remove :demo_ends_at
    end
  end

  def down do
    alter table(:companies) do
      add :demo_ends_at, :utc_datetime
    end

    create index(:companies, [:demo_ends_at], where: "demo_ends_at IS NOT NULL")
  end
end
