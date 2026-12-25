defmodule Wicketdesk.Token do
  @moduledoc """
  Private random tokens for sessions, invitation links and customers.

  The person gets the token. The database gets only its fingerprint, so a
  leaked database does not give anyone a working session or link.
  """

  @bytes 32

  @doc "Returns `{token, fingerprint}`."
  def new do
    token = @bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    {token, fingerprint(token)}
  end

  @doc "Checks the shape of a token that a customer's browser made."
  def valid?(token) do
    match?({:ok, <<_::binary-size(@bytes)>>}, Base.url_decode64(token, padding: false))
  end

  def fingerprint(token) when is_binary(token), do: :crypto.hash(:sha256, token)
end
