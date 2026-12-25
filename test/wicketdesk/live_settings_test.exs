defmodule Wicketdesk.LiveSettingsTest do
  # Not async, because it changes the environment.
  use ExUnit.Case, async: false

  @neon "postgresql://me:secret@db.example/desk?sslmode=require&channel_binding=require"

  # As long as the one Render makes.
  @secret Base.encode64(String.duplicate("k", 32))

  defp settings(env) do
    System.put_env(env)
    on_exit(fn -> env |> Map.keys() |> Enum.each(&System.delete_env/1) end)
    Config.Reader.read!("config/runtime.exs", env: :prod)[:wicketdesk]
  end

  test "Neon's address works as it is copied, and the connection stays encrypted" do
    settings =
      settings(%{
        "DATABASE_URL" => @neon,
        "SECRET_KEY_BASE" => @secret,
        "RENDER_EXTERNAL_HOSTNAME" => "desk.example"
      })

    repo = settings[Wicketdesk.Repo]
    assert repo[:ssl] == true

    address = Ecto.Repo.Supervisor.parse_url(repo[:url])
    assert address[:hostname] == "db.example"
    assert address[:database] == "desk"
    refute address[:channel_binding]
    refute address[:sslmode]

    assert settings[:registration_open]
    assert settings[:address_header] == nil
  end

  test "new sign-ups can be stopped" do
    env = %{"DATABASE_URL" => @neon, "SECRET_KEY_BASE" => @secret, "PHX_HOST" => "desk.example"}
    refute settings(Map.put(env, "OPEN_REGISTRATION", "false"))[:registration_open]
  end

  test "a secret from Render is long enough for sign-in cookies" do
    env = %{
      "DATABASE_URL" => @neon,
      "SECRET_KEY_BASE" => @secret,
      "RENDER_EXTERNAL_HOSTNAME" => "desk.example"
    }

    assert byte_size(@secret) == 44
    key = settings(env)[WicketdeskWeb.Endpoint][:secret_key_base]
    assert byte_size(key) >= 64
    refute key == @secret

    assert_raise RuntimeError, ~r/too short/, fn ->
      settings(%{env | "SECRET_KEY_BASE" => "short"})
    end
  end

  test "a missing setting is named" do
    assert_raise RuntimeError, ~r/DATABASE_URL is missing/, fn -> settings(%{}) end
  end
end
