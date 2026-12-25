import Config

# Settings fixed when the live version is built. See also runtime.exs.

config :wicketdesk, WicketdeskWeb.Endpoint,
  cache_static_manifest: "priv/static/cache_manifest.json",
  # Always use a secure connection. The host checks /health from inside.
  force_ssl: [
    rewrite_on: [:x_forwarded_proto],
    exclude: [paths: ["/health"], hosts: ["localhost", "127.0.0.1"]]
  ]

config :logger, level: :info
