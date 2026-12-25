defmodule Wicketdesk.Companies.SavedReply do
  @moduledoc "An answer that staff can put into the reply box and change."
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Chats.Message

  schema "saved_replies" do
    field :company_id, :id
    field :name, :string
    field :body, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(reply, attrs) do
    reply
    |> cast(attrs, [:name, :body])
    |> update_change(:name, &Message.clean/1)
    |> update_change(:body, &Message.clean/1)
    |> validate_required([:name, :body])
    |> validate_length(:name, max: 60)
    |> validate_length(:body, max: Message.max_length(), count: :codepoints)
    |> unique_constraint(:name,
      name: :saved_replies_company_id_name_index,
      message: "is already used"
    )
  end

  @doc "The text for one customer. `{name}` becomes their name."
  def fill(%__MODULE__{body: body}, customer_name),
    do: String.replace(body, "{name}", customer_name || "there")
end
