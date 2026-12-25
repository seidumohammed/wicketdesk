defmodule Wicketdesk.Accounts.Roles do
  @moduledoc """
  What each role may do. Every permission check in the app comes here.

  Roles are `:owner`, `:manager` and `:agent`.
  """

  @roles [:owner, :manager, :agent]

  def all, do: @roles

  @doc "Roles that someone with this role may invite, turn off or turn on."
  def manageable(:owner), do: @roles
  def manageable(:manager), do: [:agent]
  def manageable(:agent), do: []

  def can_manage?(actor_role, target_role), do: target_role in manageable(actor_role)

  def can_manage_staff?(role), do: manageable(role) != []

  def can_change_roles?(role), do: role == :owner

  def can_edit_company?(role), do: role in [:owner, :manager]

  def can_edit_saved_replies?(role), do: role in [:owner, :manager]

  @doc "The live view of the team, the figures and the log of what staff did."
  def can_see_reports?(role), do: role in [:owner, :manager]

  @doc "Deleting one customer's chat for good, for example when they ask for it."
  def can_delete_chats?(role), do: role in [:owner, :manager]

  @doc "Downloading or deleting everything the company has."
  def can_manage_data?(role), do: role == :owner

  def can_edit_websites?(role), do: role == :owner
end
