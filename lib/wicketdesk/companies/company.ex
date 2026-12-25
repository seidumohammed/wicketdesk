defmodule Wicketdesk.Companies.Company do
  @moduledoc "A company that uses Wicketdesk. All other data belongs to one."
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.OpeningHours

  schema "companies" do
    field :name, :string
    field :time_zone, :string, default: "Etc/UTC"
    field :chat_key, Ecto.UUID, autogenerate: true
    field :websites, {:array, :string}, default: []
    # How many chats one person may have at once.
    field :chat_limit, :integer, default: 4
    # See `Wicketdesk.OpeningHours`.
    field :hours, :map
    field :closed_message, :string

    timestamps(type: :utc_datetime)
  end

  @chat_limits 1..20

  def chat_limits, do: @chat_limits

  def changeset(company, attrs) do
    company
    |> cast(attrs, [:name, :time_zone, :chat_limit])
    |> update_change(:name, &Wicketdesk.Chats.Message.clean/1)
    |> validate_required([:name, :time_zone, :chat_limit])
    |> validate_length(:name, max: 80)
    |> validate_inclusion(:time_zone, Wicketdesk.TimeZones.all(), message: "is not known")
    |> validate_inclusion(:chat_limit, @chat_limits, message: "must be from 1 to 20")
  end

  @doc "Opening hours from the form. Without `limited` the company is always open."
  def hours_changeset(company, attrs) do
    changeset =
      company
      |> cast(attrs, [:closed_message])
      |> update_change(:closed_message, &Wicketdesk.Chats.Message.clean/1)
      |> validate_length(:closed_message, max: 300)

    if attrs["limited"] == "true" do
      case OpeningHours.parse(attrs["days"]) do
        {:ok, hours} -> put_change(changeset, :hours, hours)
        {:error, message} -> add_error(changeset, :hours, message)
      end
    else
      put_change(changeset, :hours, nil)
    end
  end
end
