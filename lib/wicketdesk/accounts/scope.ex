defmodule Wicketdesk.Accounts.Scope do
  @moduledoc """
  Who is asking, and for which company.

  Every function that reads or changes company data takes a scope first and
  uses its company, never a company sent by the browser.
  """

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Companies.Company

  @enforce_keys [:user, :company]
  defstruct [:user, :company]

  @doc "Builds a scope from a user with the company loaded. Returns nil for nil."
  def for_user(%User{company: %Company{} = company} = user) do
    %__MODULE__{user: user, company: company}
  end

  def for_user(nil), do: nil
end
