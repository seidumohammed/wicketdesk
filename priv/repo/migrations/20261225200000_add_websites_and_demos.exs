defmodule Wicketdesk.Repo.Migrations.AddWebsitesAndDemos do
  use Ecto.Migration

  def change do
    alter table(:companies) do
      # Where the chat box may appear, such as "https://shop.example".
      add :websites, {:array, :string}, null: false, default: []

      # Set only for a visitor's private demo copy.
      add :demo_ends_at, :utc_datetime
    end

    create index(:companies, [:demo_ends_at], where: "demo_ends_at IS NOT NULL")
  end
end
