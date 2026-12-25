defmodule Wicketdesk.Chats.Event do
  @moduledoc """
  One move of a chat. Together they are its history, and none are changed.

  `agent_id` is who has the chat afterwards. `by_id` is who moved it, or nil
  if the customer or the router did. `seq` is the newest message at the time.
  `while_closed` is set when a customer joins the queue outside opening hours.
  """
  use Ecto.Schema

  schema "chat_events" do
    field :company_id, :id
    belongs_to :chat, Wicketdesk.Chats.Chat
    field :version, :integer
    field :seq, :integer
    field :while_closed, :boolean, default: false

    field :kind, Ecto.Enum,
      values: [:queued, :assigned, :taken, :passed, :released, :handed_over, :closed]

    belongs_to :agent, Wicketdesk.Accounts.User
    belongs_to :by, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
