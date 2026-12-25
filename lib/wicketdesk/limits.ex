defmodule Wicketdesk.Limits do
  @moduledoc """
  Counts how often someone does something, and says when it is too often.

  Counts are kept in memory for one server. A restart clears them, which is
  acceptable because they only slow people down. The amounts are in
  `config/config.exs`.
  """
  use GenServer

  @table __MODULE__
  @clean_every :timer.minutes(1)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Counts one attempt by `who`.

  Returns `:ok`, or `{:error, {:too_many, seconds}}` with the time to wait.
  """
  def hit(name, who) do
    {most, seconds} = amount(name)
    now = System.monotonic_time(:second)
    # Time is cut into equal windows, and each has its own count.
    window = Integer.floor_div(now, seconds)
    ends = (window + 1) * seconds
    key = {name, who, window}

    # One step that cannot be interrupted, so two attempts never share a number.
    if :ets.update_counter(@table, key, {2, 1}, {key, 0, ends}) <= most,
      do: :ok,
      else: {:error, {:too_many, ends - now}}
  end

  @doc "Forgets the count, for example after a correct password."
  def clear(name, who) do
    :ets.match_delete(@table, {{name, who, :_}, :_, :_})
    :ok
  end

  @doc "Says a wait in words."
  def in_words(seconds) when seconds <= 60, do: "a minute"
  def in_words(seconds), do: "#{ceil(seconds / 60)} minutes"

  defp amount(name), do: :wicketdesk |> Application.fetch_env!(:limits) |> Keyword.fetch!(name)

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, write_concurrency: true])
    Process.send_after(self(), :clean, @clean_every)
    {:ok, nil}
  end

  @impl true
  def handle_info(:clean, state) do
    now = System.monotonic_time(:second)
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:"=<", :"$1", now}], [true]}])
    Process.send_after(self(), :clean, @clean_every)
    {:noreply, state}
  end
end
