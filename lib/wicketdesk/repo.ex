defmodule Wicketdesk.Repo do
  use Ecto.Repo,
    otp_app: :wicketdesk,
    adapter: Ecto.Adapters.Postgres
end
