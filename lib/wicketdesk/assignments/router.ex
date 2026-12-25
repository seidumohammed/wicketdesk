defmodule Wicketdesk.Assignments.Router do
  @moduledoc """
  Hands out one company's waiting chats.

  One of these runs for each company that has been active since the server
  started. It remembers nothing: each time something happens it reads the
  queue from the database. A crash therefore loses nothing, and it never
  checks the database while nothing happens.

  It only makes suggestions. `Wicketdesk.Assignments` checks every one again
  under a lock, so two routers for one company would still be safe.
  """
  use GenServer, restart: :transient
  require Logger

  alias Wicketdesk.{Assignments, Companies, Presence}

  @registry Wicketdesk.Assignments.Registry
  @supervisor Wicketdesk.Assignments.Supervisor
  @retry :timer.seconds(5)

  @doc "The processes this needs, for the application's supervisor."
  def children do
    [
      {Registry, keys: :unique, name: @registry},
      # Room for several crashes, so one company's trouble does not end them all.
      {DynamicSupervisor, name: @supervisor, max_restarts: 50, max_seconds: 10}
    ]
  end

  def start_link(company_id) do
    GenServer.start_link(__MODULE__, company_id, name: {:via, Registry, {@registry, company_id}})
  end

  def whereis(company_id) do
    case Registry.lookup(@registry, company_id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc "Says that something changed. Starts the company's router if needed."
  def notify(company_id) do
    cond do
      pid = whereis(company_id) -> GenServer.cast(pid, :look)
      Application.get_env(:wicketdesk, :start_routers, true) -> start(company_id)
      true -> :ok
    end
  end

  # A new router looks at the queue as it starts.
  defp start(company_id) do
    case DynamicSupervisor.start_child(@supervisor, {__MODULE__, company_id}) do
      {:error, {:already_started, pid}} -> GenServer.cast(pid, :look)
      _ -> :ok
    end
  end

  @impl true
  def init(company_id) do
    Presence.subscribe(company_id)
    Companies.subscribe(company_id)
    {:ok, company_id, {:continue, :look}}
  end

  @impl true
  def handle_continue(:look, company_id), do: look(company_id)

  @impl true
  def handle_cast(:look, company_id), do: look(company_id)

  # Someone came or went, the limit changed, or it is time to try again.
  @impl true
  def handle_info(_changed, company_id), do: look(company_id)

  defp look(company_id) do
    case Assignments.share_out(company_id, Presence.online_ids(company_id)) do
      :ok -> {:noreply, company_id}
      :gone -> {:stop, :normal, company_id}
    end
  rescue
    # A database that is asleep or restarting is not worth a crash.
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning("Sharing out chats will try again: #{Exception.message(error)}")
      Process.send_after(self(), :try_again, @retry)
      {:noreply, company_id}
  end
end
