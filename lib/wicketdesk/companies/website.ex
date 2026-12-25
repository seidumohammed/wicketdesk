defmodule Wicketdesk.Companies.Website do
  @moduledoc """
  The address of a website that may show the chat box.

  Only the part that browsers compare is kept, such as `https://shop.example`.
  These addresses go into a security header, so anything that is not a plain
  address is refused.
  """

  @name ~r/\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])\z/
  @this_computer ["localhost", "127.0.0.1"]

  @doc "Returns `{:ok, address}` or `{:error, message}`."
  def clean(text) when is_binary(text) and byte_size(text) <= 300 do
    text = String.trim(text)
    text = if text =~ "://", do: text, else: "https://" <> text

    with {:ok, %URI{userinfo: nil, host: host} = uri} when is_binary(host) <- URI.new(text),
         host = String.downcase(host),
         :ok <- check_host(host),
         :ok <- check_scheme(uri.scheme, host),
         :ok <- check_port(uri.port) do
      {:ok, "#{uri.scheme}://#{host}#{port(uri)}"}
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> not_an_address()
    end
  end

  def clean(_text), do: not_an_address()

  defp check_host(host) do
    if host in @this_computer or (host =~ @name and byte_size(host) <= 253),
      do: :ok,
      else: not_an_address()
  end

  defp check_scheme("https", _host), do: :ok
  defp check_scheme("http", host) when host in @this_computer, do: :ok
  defp check_scheme("http", _host), do: {:error, "must start with https"}
  defp check_scheme(_other, _host), do: not_an_address()

  defp check_port(port) when port in 1..65_535, do: :ok
  defp check_port(_port), do: not_an_address()

  defp port(%{scheme: "https", port: 443}), do: ""
  defp port(%{scheme: "http", port: 80}), do: ""
  defp port(%{port: port}), do: ":#{port}"

  defp not_an_address, do: {:error, "is not a website address, such as shop.example"}
end
