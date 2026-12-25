# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :wicketdesk,
  ecto_repos: [Wicketdesk.Repo],
  generators: [timestamp_type: :utc_datetime]

# How often things may happen, as {times, seconds}. "Address" means the internet
# address, which a whole office may share.
config :wicketdesk, :limits,
  sign_in: {10, 900},
  sign_in_address: {30, 900},
  register: {5, 3600},
  password: {10, 900},
  reset: {3, 3600},
  reset_address: {20, 3600},
  download: {10, 3600},
  chat_open: {120, 60},
  chat_event: {120, 60},
  chat_message: {20, 60},
  chat_message_address: {200, 60},
  new_chat: {20, 3600}

# How long someone may be offline before their chats go to a colleague.
config :wicketdesk, :handover_ms, 30_000

# How long an open inbox collects changes before it shows them together.
config :wicketdesk, :inbox_pause_ms, 250

config :wicketdesk, :registration_open, true

# How emails go out. See `Wicketdesk.Mailer`.
config :wicketdesk, :mailer, :off

# Shown on the privacy page, for questions about personal data.
config :wicketdesk, :contact_email, nil

# Configure the endpoint
config :wicketdesk, WicketdeskWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: WicketdeskWeb.ErrorHTML, json: WicketdeskWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Wicketdesk.PubSub,
  live_view: [signing_salt: "XZX22X5E"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r",
  # Windows needs special rights for the link, and we do not use what it is for.
  colocated_assets: [disable_symlink_warning: true]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  wicketdesk: [
    args:
      ~w(js/app.js js/heartbeat.js js/chat.ts js/widget.ts --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ],
  # The chat client, packed for Node. The tests name the file.
  chat_test: [
    args: ~w(--bundle --target=es2022 --format=esm --log-level=warning),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__)]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  wicketdesk: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Local times use the official time zone data in the `tz` library.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# Hide these form fields and link parameters in the logs.
config :phoenix, :filter_parameters, [
  "password",
  "token",
  "body",
  "note",
  "contact",
  "comment",
  "q"
]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
