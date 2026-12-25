defmodule Wicketdesk.DemoTest do
  use Wicketdesk.DataCase, async: false

  import Wicketdesk.ChatsFixtures
  import Wicketdesk.LimitHelpers
  import Wicketdesk.RaceHelpers

  alias Wicketdesk.{Accounts, Chats, Companies, Demo}
  alias Wicketdesk.Companies.Company

  test "each visitor gets a separate copy with its own chats" do
    {:ok, one} = Demo.start()
    {:ok, two} = Demo.start()

    assert one.company_id != two.company_id
    assert one.company.chat_key != two.company.chat_key
    assert [%{customer_name: "Mina"}, %{customer_name: "Leo"}] = Chats.list_chats(scope(one))

    [chat | _] = Chats.list_chats(scope(one))
    assert {:error, :not_found} = Chats.get_chat(scope(two), chat.id)
    assert {:error, :not_found} = Chats.send_from_staff(scope(two), chat.id, text("Hello"))
  end

  test "nobody can sign in to a demo account with a password" do
    {:ok, owner} = Demo.start()

    for password <- ["none", "", owner.hashed_password] do
      refute Accounts.get_user_by_email_and_password(owner.email, password)
    end
  end

  test "a demo collects no email addresses and has a size limit" do
    {:ok, owner} = Demo.start()

    assert {:error, :demo} =
             Companies.invite(scope(owner), %{"email" => "a@b.example", "role" => "agent"})

    set_limit(:demo_message, {0, 86_400})
    customer = %{customer_fixture(owner.company) | demo?: true}
    assert {:error, {:too_many, _}} = Chats.send_from_customer(customer, text("Hi"))

    # Real companies are not affected.
    real = owner_fixture()
    assert {:ok, _} = Chats.send_from_customer(customer_fixture(real.company), text("Hi"))
  end

  test "made-up customers exist only in a demo" do
    {:ok, owner} = Demo.start()
    assert {:ok, _} = Demo.add_customer(scope(owner))
    assert length(Chats.list_chats(scope(owner))) == 3
    assert {:error, :not_allowed} = Demo.add_customer(scope(owner_fixture()))
  end

  test "removing deletes everything in the copy, and never a real company" do
    {:ok, owner} = Demo.start()
    token = Accounts.create_session(owner)
    Demo.subscribe(owner.company_id)

    assert [_hash] = Demo.remove(owner.company_id)
    assert_receive :demo_ended
    refute Repo.get(Company, owner.company_id)
    refute Accounts.get_user_by_session_token(token)
    assert Demo.remove(owner.company_id) == []

    real = owner_fixture()
    Accounts.create_session(real)
    assert Demo.remove(real.company_id) == []
    assert Repo.get(Company, real.company_id)
  end

  test "the cleaner removes a copy when its time is up" do
    {:ok, owner} = Demo.start()
    Demo.subscribe(owner.company_id)
    Demo.Cleaner.watch(%{owner.company | demo_ends_at: DateTime.utc_now()})
    assert_receive :demo_ended
  end

  test "visitors arriving together cannot take more places than there are" do
    before = Application.fetch_env!(:wicketdesk, :demo)
    here = outside_sandbox(fn -> length(Demo.list()) end)
    Application.put_env(:wicketdesk, :demo, %{before | most: here + 2})

    on_exit(fn -> Application.put_env(:wicketdesk, :demo, before) end)

    results = at_the_same_time(List.duplicate(&Demo.start/0, 6))
    started = for {:ok, owner} <- results, do: owner.company_id

    on_exit(fn -> outside_sandbox(fn -> Enum.each(started, &Demo.remove/1) end) end)

    assert length(started) == 2
    assert Enum.count(results, &(&1 == {:error, :full})) == 4
  end
end
