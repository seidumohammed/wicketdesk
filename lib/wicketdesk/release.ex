defmodule Wicketdesk.Release do
  @moduledoc "Tasks for the live server, where Mix is not installed."

  @app :wicketdesk

  @doc "Brings the database up to date."
  def migrate do
    Application.ensure_all_started(:ssl)
    Application.load(@app)

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end
end
