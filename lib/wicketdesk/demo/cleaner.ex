defmodule Wicketdesk.Demo.Cleaner do
  @moduledoc """
  Deletes each demo copy when its time is up.

  It sets one timer for each copy and never checks the database regularly,
  so a free database can go to sleep. After a restart it reads the copies
  once and sets the timers again.
  """
  use GenServer
  require Logger

  alias Wicketdesk.{Accounts, Demo}

  @retry :timer.seconds(30)
  # Pages get this long to say goodbye before their connections are dropped.
  @goodbye :timer.seconds(2)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def watch(company), do: GenServer.cast(__MODULE__, {:watch, company.id, company.demo_ends_at})

  @impl true
  def init(_), do: {:ok, nil, {:continue, :load}}

  @impl true
  def handle_continue(:load, state) do
    load()
    {:noreply, state}
  end

  @impl true
  def handle_cast({:watch, id, ends_at}, state) do
    set_timer(id, ends_at)
    {:noreply, state}
  end

  @impl true
  def handle_info(:load, state) do
    load()
    {:noreply, state}
  end

  def handle_info({:remove, id}, state) do
    try_again_if_down({:remove, id}, fn ->
      hashes = Demo.remove(id)
      Process.send_after(self(), {:disconnect, hashes}, @goodbye)
    end)

    {:noreply, state}
  end

  def handle_info({:disconnect, hashes}, state) do
    Accounts.disconnect_live(hashes)
    {:noreply, state}
  end

  defp load do
    try_again_if_down(:load, fn ->
      for company <- Demo.list(), do: set_timer(company.id, company.demo_ends_at)
    end)
  end

  defp set_timer(id, ends_at) do
    wait = max(DateTime.diff(ends_at, DateTime.utc_now(), :millisecond), 0)
    Process.send_after(self(), {:remove, id}, wait)
  end

  # A database that is asleep or restarting must not take the app down.
  defp try_again_if_down(message, fun) do
    fun.()
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning("Demo cleaning will try again: #{Exception.message(error)}")
      Process.send_after(self(), message, @retry)
  end
end
