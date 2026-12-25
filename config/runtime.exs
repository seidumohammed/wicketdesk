import Config

# Read each time the app starts, in every environment. The live server gets
# its settings from environment variables. README.md lists them.

config :wicketdesk, WicketdeskWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "8070"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :wicketdesk, WicketdeskWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        ~r"priv/gettext/.*\.po$"E,
        ~r"lib/wicketdesk_web/router\.ex$"E,
        ~r"lib/wicketdesk_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  required = fn name ->
    System.get_env(name) || raise "The setting #{name} is missing. See README.md."
  end

  # Neon adds settings after a "?" that the database driver does not accept.
  # They only ask for encryption, which is set here.
  [database_url | _] = String.split(required.("DATABASE_URL"), "?")

  # The connection is encrypted and the server's certificate is checked.
  # Turn this off only for a database on the same computer.
  config :wicketdesk, Wicketdesk.Repo,
    url: database_url,
    ssl: System.get_env("DATABASE_SSL") != "false",
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "5"))

  # Render makes a secret of 44 characters and Phoenix needs at least 64. The
  # hash is longer, always the same, and as hard to guess as the secret.
  secret = required.("SECRET_KEY_BASE")
  if byte_size(secret) < 40, do: raise("SECRET_KEY_BASE is too short. Use 40 characters or more.")
  secret_key_base = :sha512 |> :crypto.hash(secret) |> Base.encode64()

  # Render sets RENDER_EXTERNAL_HOSTNAME. PHX_HOST is for a domain of your own.
  host = System.get_env("PHX_HOST") || required.("RENDER_EXTERNAL_HOSTNAME")

  config :wicketdesk, WicketdeskWeb.Endpoint,
    server: true,
    url: [host: host, port: 443, scheme: "https"],
    # All addresses, in both the older and the newer form.
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}],
    secret_key_base: secret_key_base

  # The header in which the host's proxy puts the visitor's address. Name one
  # only if visitors cannot set it themselves, or the limits can be avoided.
  config :wicketdesk, :address_header, System.get_env("CLIENT_ADDRESS_HEADER")

  # Anyone may create a company, unless this is set to "false".
  config :wicketdesk, :registration_open, System.get_env("OPEN_REGISTRATION") != "false"

  # Without both of these no email is sent, and the pages say so.
  key = System.get_env("BREVO_API_KEY", "")
  from = System.get_env("EMAIL_FROM", "")
  if key != "" and from != "", do: config(:wicketdesk, :mailer, {:brevo, key, from})

  config :wicketdesk, :contact_email, System.get_env("CONTACT_EMAIL")
end
