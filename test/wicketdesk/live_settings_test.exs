defmodule Wicketdesk.LiveSettingsTest do
  # Not async, because it changes the environment.
  use ExUnit.Case, async: false

  @neon "postgresql://me:secret@db.example/desk?sslmode=require&channel_binding=require"

  defp settings(env) do
    System.put_env(env)
    on_exit(fn -> env |> Map.keys() |> Enum.each(&System.delete_env/1) end)
    Config.Reader.read!("config/runtime.exs", env: :prod)[:wicketdesk]
  end

  test "Neon's address works as it is copied, and the connection stays encrypted" do
    settings =
      settings(%{
        "DATABASE_URL" => @neon,
        "SECRET_KEY_BASE" => "x",
        "RENDER_EXTERNAL_HOSTNAME" => "desk.example"
      })

    repo = settings[Wicketdesk.Repo]
    assert repo[:ssl] == true

    address = Ecto.Repo.Supervisor.parse_url(repo[:url])
    assert address[:hostname] == "db.example"
    assert address[:database] == "desk"
    refute address[:channel_binding]
    refute address[:sslmode]

    refute settings[:registration_open]
    assert settings[:address_header] == nil
  end

  test "a missing setting is named" do
    assert_raise RuntimeError, ~r/DATABASE_URL is missing/, fn -> settings(%{}) end
  end
end
