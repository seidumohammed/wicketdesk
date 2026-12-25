defmodule Wicketdesk.Companies.Company do
  @moduledoc "A company that uses Wicketdesk. All other data belongs to one."
  use Ecto.Schema
  import Ecto.Changeset

  schema "companies" do
    field :name, :string
    field :time_zone, :string, default: "Etc/UTC"
    field :chat_key, Ecto.UUID, autogenerate: true
    field :websites, {:array, :string}, default: []
    # How many chats one person may have at once.
    field :chat_limit, :integer, default: 4

    timestamps(type: :utc_datetime)
  end

  @chat_limits 1..20

  def chat_limits, do: @chat_limits

  def changeset(company, attrs) do
    company
    |> cast(attrs, [:name, :time_zone, :chat_limit])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name, :time_zone, :chat_limit])
    |> validate_length(:name, max: 80)
    |> validate_inclusion(:time_zone, Wicketdesk.TimeZones.all(), message: "is not known")
    |> validate_inclusion(:chat_limit, @chat_limits, message: "must be from 1 to 20")
  end
end
