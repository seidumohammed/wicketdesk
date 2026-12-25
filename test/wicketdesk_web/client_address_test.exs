defmodule WicketdeskWeb.ClientAddressTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WicketdeskWeb.ClientAddress

  defp address(headers, remote \\ {10, 0, 0, 1}) do
    conn = %{conn(:get, "/") | remote_ip: remote, req_headers: headers}
    conn = ClientAddress.put(conn)

    # Pages and sockets must agree.
    from_socket = ClientAddress.from_socket(%{x_headers: conn.req_headers})
    assert from_socket == ClientAddress.get(conn)
    assert length(get_req_header(conn, "x-wicketdesk-address")) == 1
    from_socket
  end

  test "headers are ignored unless the host is known to set one" do
    assert address([{"cf-connecting-ip", "203.0.113.9"}, {"x-forwarded-for", "203.0.113.9"}]) ==
             "10.0.0.1"
  end

  test "nobody can choose their own address" do
    assert address([{"x-wicketdesk-address", "203.0.113.9"}]) == "10.0.0.1"
  end

  test "the chosen header is used when it holds one real address" do
    Application.put_env(:wicketdesk, :address_header, "cf-connecting-ip")
    on_exit(fn -> Application.delete_env(:wicketdesk, :address_header) end)

    assert address([{"cf-connecting-ip", "203.0.113.9"}]) == "203.0.113.9"
    assert address([{"cf-connecting-ip", "rubbish"}]) == "10.0.0.1"

    assert address([{"cf-connecting-ip", "1.1.1.1"}, {"cf-connecting-ip", "2.2.2.2"}]) ==
             "10.0.0.1"

    # The last half of a newer address changes freely within one home.
    assert address([{"cf-connecting-ip", "2001:db8:1:2:aaaa::1"}]) ==
             address([{"cf-connecting-ip", "2001:db8:1:2:bbbb::9"}])
  end

  test "an older address written the newer way counts as the same one" do
    assert address([], {0, 0, 0, 0, 0, 0xFFFF, 0x0A00, 0x0001}) == "10.0.0.1"
  end
end
