defmodule Wicketdesk.Chats.Rating do
  @moduledoc """
  What a customer thought of a chat that was closed.

  `version` is the move that closed it. A chat that is opened and closed again
  can be rated again. `user` is who closed it.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Chats.Message

  @longest 500

  schema "chat_ratings" do
    field :company_id, :id
    field :chat_id, :id
    field :version, :integer
    field :good, :boolean
    field :comment, :string, redact: true
    belongs_to :user, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  def longest_comment, do: @longest

  def changeset(rating, attrs) do
    rating
    |> cast(attrs, [:good, :comment])
    |> update_change(:comment, &Message.clean/1)
    |> validate_required([:good])
    |> validate_length(:comment, max: @longest, count: :codepoints)
  end
end
