import Config

# Quick password hashing, only in tests
config :wicketdesk, :password_rounds, 1

config :wicketdesk, :mailer, :test

# Tests look at the page right after a change. One test sets the real pause.
config :wicketdesk, :inbox_pause_ms, 0

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :wicketdesk, Wicketdesk.Repo,
  username: "wicketdesk",
  password: "wicketdesk_dev_only",
  hostname: "127.0.0.1",
  port: 5441,
  database: "wicketdesk_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  # Small on purpose. Each connection is a separate PostgreSQL process.
  pool_size: 10

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :wicketdesk, WicketdeskWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "AiVNcZCI7irXRcV7XPU7yJ5oJ8MpOEw/YNlxBoewvtrxXrM5OoTvSvssTUNT/3Zm",
  server: false

# Most tests share one hidden transaction, which a router could not see into.
# The ones about routers turn them on.
config :wicketdesk, :start_routers, false

# Notice a stopped server in one second instead of 30, for the test with two.
config :wicketdesk, Wicketdesk.Presence, broadcast_period: 200, down_period: 1_000

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Tests act far faster than people. The ones about limits set their own.
config :wicketdesk,
       :limits,
       Map.new(
         ~w(sign_in sign_in_address register password reset reset_address download chat_open chat_event chat_message
            chat_message_address new_chat)a,
         &{&1, {1_000_000, 3600}}
       )
       |> Map.to_list()
