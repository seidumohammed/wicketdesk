defmodule Wicketdesk.TestServer do
  @moduledoc """
  Runs Wicketdesk as separate servers, which can be stopped like real ones.

  Each is an operating system process of its own. They share a database that
  no other test uses, and are connected to each other.
  """

  import Ecto.Query

  alias Wicketdesk.Assignments.Router
  alias Wicketdesk.Chats.{Chat, Event}
  alias Wicketdesk.{Presence, Repo}

  ## Called by a test

  @doc "Starts a server and connects it to `others`."
  def start(others \\ [], settings \\ []) do
    {:ok, peer, node} =
      :peer.start(%{
        name: ~c"desk_#{free_port()}",
        host: ~c"127.0.0.1",
        longnames: true,
        connection: :standard_io,
        args:
          Enum.flat_map(:code.get_path(), &[~c"-pa", &1]) ++
            [
              ~c"-epmd_module",
              ~c"Elixir.Wicketdesk.FixedPorts",
              ~c"-start_epmd",
              ~c"false",
              ~c"-setcookie",
              ~c"wicketdesk_test",
              ~c"-kernel",
              ~c"inet_dist_use_interface",
              ~c"{127,0,0,1}",
              ~c"-kernel",
              ~c"logger_level",
              ~c"warning"
            ]
      })

    config =
      for app <- [:wicketdesk, :phoenix, :logger, :elixir],
          do: {app, Application.get_all_env(app)}

    :ok = call({peer, node}, :boot, [config, settings], 60_000)
    for {_, other} <- others, do: true = :peer.call(peer, Node, :connect, [other])
    {peer, node}
  end

  @doc "Ends a server at once, as when a computer loses power."
  def crash({peer, _node}) do
    ref = Process.monitor(peer)
    :peer.cast(peer, :erlang, :halt, [1, [flush: false]])

    receive do
      {:DOWN, ^ref, _, _, _} -> :ok
    after
      10_000 -> raise "the server did not stop"
    end
  end

  def running?({peer, _node}), do: Process.alive?(peer)

  @doc "Runs a function of this module on the server."
  def call({peer, _node}, function, args, timeout \\ 10_000),
    do: :peer.call(peer, __MODULE__, function, args, timeout)

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  ## Run on a server

  def boot(config, settings) do
    {:ok, _} = Application.ensure_all_started(:elixir)
    Application.put_all_env(config, persistent: true)
    repo = Application.fetch_env!(:wicketdesk, Repo)

    repo =
      Keyword.merge(repo,
        database: "#{repo[:database]}_servers",
        pool: DBConnection.ConnectionPool,
        pool_size: 4
      )

    settings = Keyword.merge([start_routers: true, handover_ms: 1_000], settings)
    Application.put_all_env([wicketdesk: [{Repo, repo} | settings]], persistent: true)

    if Repo.__adapter__().storage_up(repo) not in [:ok, {:error, :already_up}],
      do: raise("no database")

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Repo, &Ecto.Migrator.run(&1, :up, all: true, log: false))

    {:ok, _} = Application.ensure_all_started(:wicketdesk)
    :ok
  end

  @doc "A company with one agent for each name, and no chats."
  def company(names) do
    owner = Wicketdesk.AccountsFixtures.owner_fixture()

    {owner,
     Enum.map(
       names,
       &Wicketdesk.AccountsFixtures.staff_fixture(owner.company, :agent, %{name: &1})
     )}
  end

  def delete_company(owner), do: Repo.delete!(owner.company)

  def new_chats(owner, count) do
    import Wicketdesk.ChatsFixtures
    staff = Wicketdesk.AccountsFixtures.scope(owner)
    for _ <- 1..count, do: chat_fixture(customer_fixture(owner.company), staff).id
  end

  def open_page(user) do
    page = spawn(fn -> Process.sleep(:infinity) end)
    :ok = Presence.join(page, user)
    Router.notify(user.company_id)
    page
  end

  def close_page(page), do: Process.exit(page, :kill)
  def look(company_id), do: Router.notify(company_id)
  def online(company_id), do: company_id |> Presence.online_ids() |> Enum.sort()

  @doc "How many chats each person has. The queue is `nil`."
  def holders(company_id) do
    Repo.all(from c in Chat, where: c.company_id == ^company_id, select: c.agent_id)
    |> Enum.frequencies()
  end

  def deadline(user), do: Repo.reload!(user).away_deadline

  @doc "The history of each chat, oldest first."
  def histories(company_id) do
    Repo.all(
      from e in Event,
        where: e.company_id == ^company_id,
        order_by: [e.chat_id, e.version],
        select: {e.chat_id, {e.version, e.kind, e.agent_id}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.values()
  end
end
