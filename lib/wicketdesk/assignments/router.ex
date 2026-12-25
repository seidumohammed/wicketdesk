defmodule Wicketdesk.Assignments.Router do
  @moduledoc """
  Hands out one company's waiting chats.

  One of these runs for each company that has been active since the server
  started. It remembers nothing: each time something happens it reads the
  queue from the database. A crash therefore loses nothing, and it never
  checks the database while nothing happens. Its one timer is for the next
  saved deadline of someone who went offline.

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
    {:ok, %{company_id: company_id, timer: nil}, {:continue, :look}}
  end

  @impl true
  def handle_continue(:look, state), do: look(state)

  @impl true
  def handle_cast(:look, state), do: look(state)

  # Someone came or went, a setting changed, a deadline has passed, or it is
  # time to try again.
  @impl true
  def handle_info(_changed, state), do: look(state)

  defp look(%{company_id: company_id} = state) do
    forget_requests()

    case Assignments.share_out(company_id, Presence.online_ids(company_id), not_before()) do
      {:ok, nil} -> {:noreply, wake_in(state, nil)}
      {:ok, deadline} -> {:noreply, wake_in(state, until(deadline))}
      :gone -> {:stop, :normal, state}
    end
  rescue
    # A database that is asleep or restarting is not worth a crash.
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning("Sharing out chats will try again: #{Exception.message(error)}")
      {:noreply, wake_in(state, @retry)}
  end

  # One look answers every request that came before it. In a rush there may be
  # hundreds of them waiting.
  defp forget_requests do
    receive do
      {:"$gen_cast", :look} -> forget_requests()
    after
      0 -> :ok
    end
  end

  # Nobody loses their chats because the server restarted.
  defp not_before do
    :wicketdesk
    |> Application.fetch_env!(:started_at)
    |> DateTime.add(Assignments.grace(), :millisecond)
  end

  # A little late, so that the deadline has passed for certain.
  defp until(deadline),
    do: max(DateTime.diff(deadline, DateTime.utc_now(), :millisecond), 0) + 50

  # Only one timer at a time. The next deadline is always read again.
  defp wake_in(state, time) do
    if state.timer, do: Process.cancel_timer(state.timer)
    %{state | timer: time && Process.send_after(self(), :time_passed, time)}
  end
end
