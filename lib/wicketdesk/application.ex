defmodule Wicketdesk.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # After a start everyone looks offline. This gives them time to come back.
    Application.put_env(:wicketdesk, :started_at, DateTime.utc_now())

    children =
      [
        Wicketdesk.Repo,
        {Phoenix.PubSub, name: Wicketdesk.PubSub},
        Wicketdesk.Presence,
        Wicketdesk.Limits,
        {Task.Supervisor, name: Wicketdesk.Tasks}
      ] ++
        Wicketdesk.Assignments.Router.children() ++
        [
          WicketdeskWeb.Endpoint
        ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Wicketdesk.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    WicketdeskWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
