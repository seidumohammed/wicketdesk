defmodule Wicketdesk.Chats.Customer do
  @moduledoc """
  A customer asking, and the company they are asking.

  This does for customers what a scope does for staff. The fingerprint comes
  from a private token in their browser, and it only ever opens their own chat.
  """

  @enforce_keys [:company_id, :token_hash]
  @derive {Inspect, only: [:company_id]}
  defstruct [:company_id, :token_hash, demo?: false]
end
