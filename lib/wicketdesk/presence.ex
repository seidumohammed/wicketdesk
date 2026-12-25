defmodule Wicketdesk.Presence do
  @moduledoc """
  Who has a staff page open. Several tabs count as one person.

  This is a hint for choosing people. Whether someone may have a chat is
  always checked in the database.
  """
  use Phoenix.Presence, otp_app: :wicketdesk, pubsub_server: Wicketdesk.PubSub

  alias Wicketdesk.Accounts.User

  @doc "Counts a person as online for as long as the process `pid` lives."
  def join(pid, %User{} = user) do
    with {:ok, _} <- track(pid, topic(user.company_id), user.id, %{}), do: :ok
  end

  def leave(pid, %User{} = user), do: untrack(pid, topic(user.company_id), user.id)

  @doc ~s(Sends a broadcast with the event "presence_diff" when someone comes or goes.)
  def subscribe(company_id), do: Phoenix.PubSub.subscribe(Wicketdesk.PubSub, topic(company_id))

  def online_ids(company_id) do
    company_id |> topic() |> list() |> Map.keys() |> MapSet.new(&String.to_integer/1)
  end

  defp topic(company_id), do: "staff:#{company_id}"
end
