defmodule Wicketdesk.Activity.Action do
  @moduledoc "Something a member of staff did, apart from moving a chat."
  use Ecto.Schema

  schema "staff_actions" do
    field :company_id, :id

    field :kind, Ecto.Enum,
      values: [
        :invited,
        :cancelled_invitation,
        :joined,
        :changed_role,
        :turned_off,
        :turned_on,
        :changed_company,
        :changed_hours,
        :saved_reply,
        :deleted_reply,
        :added_website,
        :removed_website,
        :started_chats,
        :stopped_chats,
        :downloaded_report,
        :downloaded_data,
        :deleted_chat
      ]

    field :detail, :string
    belongs_to :user, Wicketdesk.Accounts.User
    belongs_to :target, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
