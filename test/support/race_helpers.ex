defmodule Wicketdesk.RaceHelpers do
  @moduledoc """
  For tests of people acting at the same moment.

  Ordinary tests share one database connection, which would hide a race.
  These use separate real connections and delete their company afterwards.
  """
  import Ecto.Query
  import ExUnit.Callbacks
  import Wicketdesk.AccountsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Repo

  def outside_sandbox(fun), do: Sandbox.unboxed_run(Repo, fun)

  def at_the_same_time(funs) do
    tasks =
      for fun <- funs do
        Task.async(fn ->
          outside_sandbox(fn ->
            receive do: (:go -> :ok)
            fun.()
          end)
        end)
      end

    for task <- tasks, do: send(task.pid, :go)
    Task.await_many(tasks)
  end

  # `on_exit` runs in its own process, so it cleans up even after a crash.
  def with_company(fun) do
    owner = outside_sandbox(fn -> owner_fixture() end)

    on_exit(fn ->
      outside_sandbox(fn ->
        Repo.delete_all(from c in Company, where: c.id == ^owner.company_id)
      end)
    end)

    fun.(owner)
  end
end
