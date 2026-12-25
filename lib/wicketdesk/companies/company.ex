defmodule Wicketdesk.Companies.Company do
  @moduledoc "A company that uses Wicketdesk. All other data belongs to one."
  use Ecto.Schema
  import Ecto.Changeset

  schema "companies" do
    field :name, :string
    field :time_zone, :string, default: "Etc/UTC"
    field :chat_key, Ecto.UUID, autogenerate: true
    field :websites, {:array, :string}, default: []
    field :demo_ends_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def changeset(company, attrs) do
    company
    |> cast(attrs, [:name, :time_zone])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name, :time_zone])
    |> validate_length(:name, max: 80)
    |> validate_inclusion(:time_zone, Wicketdesk.TimeZones.all(), message: "is not known")
  end
end
