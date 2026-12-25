defmodule WicketdeskWeb.CustomerSocket do
  @moduledoc """
  The connection for customers, who have no account.

  Connecting proves nothing. The channel checks the company and the
  customer's token when it is joined.
  """
  use Phoenix.Socket

  alias WicketdeskWeb.ClientAddress

  channel "chat", WicketdeskWeb.CustomerChannel

  @impl true
  def connect(_params, socket, connect_info),
    do: {:ok, assign(socket, :address, ClientAddress.from_socket(connect_info))}

  @impl true
  def id(_socket), do: nil
end
