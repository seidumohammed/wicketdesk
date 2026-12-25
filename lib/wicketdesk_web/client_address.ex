defmodule WicketdeskWeb.ClientAddress do
  @moduledoc """
  Finds the internet address of the person asking, for the limits.

  On a hosted server every request comes from the host's proxy, which puts
  the real address in a header. Which header can be trusted depends on the
  host, so its name is a setting. Without the setting, headers are ignored,
  because anyone can send one.
  """
  import Plug.Conn

  # Sockets can only read headers that start with "x-".
  @header "x-wicketdesk-address"

  def put(conn) do
    address = conn |> from_proxy() |> Kernel.||(conn.remote_ip) |> group()

    # Replaces anything the browser sent under this name.
    put_req_header(conn, @header, address)
  end

  def get(conn), do: conn |> get_req_header(@header) |> List.first("unknown")

  def from_socket(%{x_headers: headers}) do
    Enum.find_value(headers, "unknown", fn {name, value} -> name == @header && value end)
  end

  def from_socket(_connect_info), do: "unknown"

  defp from_proxy(conn) do
    with name when is_binary(name) <- Application.get_env(:wicketdesk, :address_header),
         [value] <- get_req_header(conn, name),
         {:ok, address} <- value |> String.to_charlist() |> :inet.parse_strict_address() do
      address
    else
      _ -> nil
    end
  end

  # One home gets a whole block of newer addresses, so the block is counted.
  defp group({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: group({div(high, 256), rem(high, 256), div(low, 256), rem(low, 256)})

  defp group({a, b, c, d, _, _, _, _}), do: group_text({a, b, c, d, 0, 0, 0, 0})
  defp group(address), do: group_text(address)

  defp group_text(address), do: address |> :inet.ntoa() |> to_string()
end
