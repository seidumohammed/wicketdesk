defmodule Wicketdesk.Password do
  @moduledoc """
  Stores passwords as salted PBKDF2-SHA512 hashes, using Erlang's `:crypto`.

  Phoenix suggests the `pbkdf2_elixir` library on Windows. It does the same
  sum in Elixir and took about 4 seconds for each password here. The built-in
  function took about 1 second, with more rounds.

  The number of rounds is saved with each hash, so it can be raised later
  without breaking existing passwords. Hashing is slow on purpose: never do
  it inside a database transaction.
  """

  @rounds Application.compile_env(:wicketdesk, :password_rounds, 210_000)
  @salt_bytes 16
  @hash_bytes 64

  def hash(password) when is_binary(password) do
    salt = :crypto.strong_rand_bytes(@salt_bytes)
    encode(@rounds, salt, derive(password, salt, @rounds))
  end

  def valid?(password, stored) when is_binary(password) and is_binary(stored) do
    ["", "pbkdf2-sha512", rounds, salt, hash] = String.split(stored, "$")
    salt = Base.decode64!(salt)

    # Compares in constant time, so the answer's speed gives nothing away.
    :crypto.hash_equals(
      derive(password, salt, String.to_integer(rounds)),
      Base.decode64!(hash)
    )
  end

  @doc "Takes as long as a real check. Used when there is no such account."
  def pretend_to_check do
    derive("no such account", <<0::size(@salt_bytes)-unit(8)>>, @rounds)
    false
  end

  defp derive(password, salt, rounds) do
    :crypto.pbkdf2_hmac(:sha512, password, salt, rounds, @hash_bytes)
  end

  defp encode(rounds, salt, hash) do
    "$pbkdf2-sha512$#{rounds}$#{Base.encode64(salt)}$#{Base.encode64(hash)}"
  end
end
