defmodule Wicketdesk.Accounts.PasswordReset do
  @moduledoc "A link that lets one person choose a new password, once."
  use Ecto.Schema

  schema "password_resets" do
    field :token_hash, :binary, redact: true
    belongs_to :user, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
