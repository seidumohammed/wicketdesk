defmodule Wicketdesk.FixedPorts do
  @moduledoc """
  Lets test servers find each other on this computer.

  Erlang normally does this with a separate program that keeps running and
  listens to the network. Here the port is part of the server's name, as in
  `desk_45001@127.0.0.1`. The functions are the ones `erl_epmd` has.
  """

  def start_link, do: :ignore
  def register_node(name, port), do: register_node(name, port, :inet)
  def register_node(_name, _port, _family), do: {:ok, 1}
  def listen_port_please(name, _host), do: {:ok, port(name)}
  def address_please(_name, host, family), do: :inet.getaddr(host, family)
  def port_please(name, host), do: port_please(name, host, :infinity)
  def port_please(name, _host, _timeout), do: {:port, port(name), 6}
  def names(_host), do: {:error, :address}

  defp port(name),
    do: name |> to_string() |> String.split("_") |> List.last() |> String.to_integer()
end
