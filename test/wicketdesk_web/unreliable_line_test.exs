defmodule WicketdeskWeb.UnreliableLineTest do
  @moduledoc """
  The main promise: no accepted message is lost or shown twice.

  Two tabs of one customer run the real browser code in Node, over real
  connections that are cut at random. An agent answers from the inbox and
  has to open the page again several times. At the end every screen must
  match the database exactly.

  This uses separate real database connections, as in production, and deletes
  its data afterwards.
  """
  use ExUnit.Case, async: false
  use WicketdeskWeb, :verified_routes

  import Ecto.Query
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Wicketdesk.AccountsFixtures
  import WicketdeskWeb.ConnCase, only: [sign_in: 2]

  alias Ecto.Adapters.SQL.Sandbox

  alias Wicketdesk.Assignments
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Chat
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Repo

  @endpoint WicketdeskWeb.Endpoint

  @from_each_tab 50
  @from_staff 40

  @tag timeout: 90_000
  test "every screen matches the database after many lost connections" do
    Sandbox.mode(Repo, :auto)
    owner = owner_fixture()

    on_exit(fn ->
      Repo.delete_all(from c in Company, where: c.id == ^owner.company_id)
      Sandbox.mode(Repo, :manual)
    end)

    conn = sign_in(build_conn(), owner)
    script = pack_client()

    server =
      start_supervised!(
        {Bandit, plug: WicketdeskWeb.Endpoint, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)

    args = [
      script,
      "ws://127.0.0.1:#{port}/customer",
      owner.company.chat_key,
      "#{@from_each_tab}",
      "#{@from_staff}"
    ]

    customer = Task.async(fn -> System.cmd("node", args) end)
    chat = wait_for_chat(owner)
    {:ok, chat} = Assignments.take(scope(owner), chat)
    view = answer(conn, chat)

    assert {json, 0} = Task.await(customer, 60_000)
    result = Jason.decode!(json)

    # The test is only worth something if the line really was bad.
    assert result["cuts"] >= 5
    assert result["dropped"] >= 1
    assert result["settled"], inspect(result["tabs"])

    saved = scope(owner) |> Chats.messages_after(chat, 0) |> Enum.map(&[&1.seq, &1.body])
    total = 2 * @from_each_tab + @from_staff
    assert Enum.map(saved, &hd/1) == Enum.to_list(1..total)

    # Everything that was sent is there once, and each sender's order is kept.
    texts = Enum.map(saved, &List.last/1)
    staff = Enum.map(1..@from_staff, &"s#{&1}")
    assert Enum.sort(texts) == Enum.sort(result["sent"] ++ staff)

    for sender <- ~w(a b s) do
      sent = Enum.filter(result["sent"] ++ staff, &String.starts_with?(&1, sender))
      assert Enum.filter(texts, &String.starts_with?(&1, sender)) == sent
    end

    assert result["screens"] == [saved, saved]
    assert on_screen(view) == texts
  end

  defp answer(conn, chat) do
    {:ok, first, _html} = live(conn, ~p"/inbox/#{chat}")

    Enum.reduce(1..@from_staff, first, fn i, view ->
      view |> form("#reply-form-#{chat.id}", reply: %{body: "s#{i}"}) |> render_submit()
      Process.sleep(50)

      if rem(i, 15) == 0 do
        {:ok, reopened, _html} = live(conn, ~p"/inbox/#{chat}")
        reopened
      else
        view
      end
    end)
  end

  defp on_screen(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(".bubble")
    |> Enum.map(&LazyHTML.text/1)
  end

  defp wait_for_chat(owner, tries \\ 200) do
    case Repo.get_by(Chat, company_id: owner.company_id) do
      nil when tries > 0 ->
        Process.sleep(50)
        wait_for_chat(owner, tries - 1)

      %Chat{} = chat ->
        chat
    end
  end

  defp pack_client do
    folder = Path.join(System.tmp_dir!(), "wicketdesk-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(folder) end)
    file = Path.join(folder, "unreliable_line.mjs")

    {:ok, _} = Application.ensure_all_started(:esbuild)
    assert Esbuild.run(:chat_test, ["test/unreliable_line.ts", "--outfile=#{file}"]) == 0
    file
  end
end
