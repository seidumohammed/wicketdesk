defmodule WicketdeskWeb.DeletedChatTest do
  @moduledoc """
  What a customer sees when the company deletes their chat.

  Numbers start at 1 again in the next chat. A browser that still counts
  from the old one would ignore every new message, so this runs the real
  browser code in Node.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Wicketdesk.AccountsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Chat
  alias Wicketdesk.Companies
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Repo

  @tag timeout: 60_000
  test "the screen is emptied and the next message starts a new chat" do
    Sandbox.mode(Repo, :auto)
    owner = owner_fixture()
    folder = Path.join(System.tmp_dir!(), "wicketdesk-#{System.unique_integer([:positive])}")

    on_exit(fn ->
      Repo.delete_all(from c in Company, where: c.id == ^owner.company_id)
      Sandbox.mode(Repo, :manual)
      File.rm_rf!(folder)
    end)

    server =
      start_supervised!(
        {Bandit, plug: WicketdeskWeb.Endpoint, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    {:ok, _} = Application.ensure_all_started(:esbuild)
    script = Path.join(folder, "deleted_chat.mjs")
    assert Esbuild.run(:chat_test, ["test/deleted_chat.ts", "--outfile=#{script}"]) == 0

    customer =
      Port.open({:spawn_executable, System.find_executable("node")}, [
        :binary,
        line: 10_000,
        args: [script, "ws://127.0.0.1:#{port}/customer", owner.company.chat_key]
      ])

    assert %{"screen" => [[1, "one"], [2, "two"], [3, "three"]]} = answer(customer)
    delete_chat(owner)
    go_on(customer)
    assert %{"screen" => []} = answer(customer)
    assert %{"screen" => [[1, "four"], [2, "five"]], "unsent" => 0} = answer(customer)

    assert %{} = answer(customer)
    delete_chat(owner)
    go_on(customer)
    assert %{"screen" => [[1, "six"]], "unsent" => 0, "refused" => false} = answer(customer)

    {:ok, _} = Companies.delete_company(scope(owner), valid_password(), owner.company.name)
    go_on(customer)
    assert %{"refused" => true} = answer(customer)
  end

  defp delete_chat(owner) do
    chat = Repo.get_by!(Chat, company_id: owner.company_id)
    assert {:ok, _} = Chats.delete(scope(owner), chat)
  end

  defp go_on(customer), do: Port.command(customer, "\n")

  defp answer(customer) do
    assert_receive {^customer, {:data, {:eol, line}}}, 15_000
    Jason.decode!(line)
  end
end
