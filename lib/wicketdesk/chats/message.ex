defmodule Wicketdesk.Chats.Message do
  @moduledoc """
  One message. Its `seq` is its place in the chat: 1, 2, 3.

  `client_id` is made by the sender's screen before sending. If the same
  message arrives twice, both copies carry the same one.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Accounts.User

  @max_length 2000

  schema "messages" do
    field :company_id, :id
    field :chat_id, :id
    field :sender, Ecto.Enum, values: [:customer, :staff]
    field :seq, :integer
    field :client_id, Ecto.UUID
    field :body, :string, redact: true
    belongs_to :user, User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def max_length, do: @max_length

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:client_id, :body])
    |> update_change(:body, &clean/1)
    |> validate_required([:client_id, :body])
    |> validate_length(:body, max: @max_length, count: :codepoints)
    |> unique_constraint(:client_id, name: :messages_chat_id_client_id_index)
  end

  @doc "Trims text and drops the zero character, which PostgreSQL cannot store."
  def clean(nil), do: nil

  def clean(text) do
    case text |> String.replace("\0", "") |> String.trim() do
      "" -> nil
      text -> text
    end
  end
end
