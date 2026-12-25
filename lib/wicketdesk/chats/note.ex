defmodule Wicketdesk.Chats.Note do
  @moduledoc """
  A private note. Only staff ever see one.

  `after_seq` is the number of the newest message when it was written, which
  is its place in the conversation.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Chats.Message

  schema "chat_notes" do
    field :company_id, :id
    field :chat_id, :id
    field :after_seq, :integer
    field :client_id, Ecto.UUID
    field :body, :string, redact: true
    belongs_to :user, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(note, attrs) do
    note
    |> cast(attrs, [:client_id, :body])
    |> update_change(:body, &Message.clean/1)
    |> validate_required([:client_id, :body])
    |> validate_length(:body, max: Message.max_length(), count: :codepoints)
  end
end
