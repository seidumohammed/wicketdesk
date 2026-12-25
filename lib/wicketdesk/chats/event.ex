defmodule Wicketdesk.Chats.Event do
  @moduledoc """
  One move of a chat. Together they are its history, and none are changed.

  `agent_id` is who has the chat afterwards. `by_id` is who moved it, or nil
  if the customer or the router did.
  """
  use Ecto.Schema

  schema "chat_events" do
    field :company_id, :id
    field :chat_id, :id
    field :version, :integer
    field :kind, Ecto.Enum, values: [:queued, :assigned, :taken, :released, :handed_over, :closed]
    field :agent_id, :id
    field :by_id, :id

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
