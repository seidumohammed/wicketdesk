defmodule Wicketdesk.Accounts.Session do
  @moduledoc "One signed-in browser. Deleting the row signs that browser out."
  use Ecto.Schema

  schema "sessions" do
    field :token_hash, :binary, redact: true
    belongs_to :user, Wicketdesk.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
