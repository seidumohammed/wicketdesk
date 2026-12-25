defmodule Wicketdesk.CompanyDataTest do
  @moduledoc "Taking a copy of a company's data, and deleting data for good."
  use Wicketdesk.DataCase, async: true

  import Ecto.Query
  import Wicketdesk.AccountsFixtures
  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Accounts, Activity, Assignments, Chats, Companies, CompanyData, Repo}
  alias Wicketdesk.SampleHistory
  alias Wicketdesk.Chats.{Chat, Event, Message, Note, Rating}
  alias Wicketdesk.Companies.Company

  Code.require_file("../../priv/repo/sample_history.ex", __DIR__)

  # Every table that belongs to a company, read from the database itself, so a
  # table added later is not forgotten.
  defp rows_of(company_id) do
    %{rows: tables} =
      Repo.query!("""
      SELECT table_name FROM information_schema.columns
      WHERE column_name = 'company_id' AND table_schema = 'public'
      """)

    Map.new(tables, fn [table] ->
      %{rows: [[count]]} =
        Repo.query!("SELECT count(*) FROM #{table} WHERE company_id = $1", [company_id])

      {table, count}
    end)
  end

  defp busy_company do
    owner = owner_fixture(%{company: "Fern House"})
    agent = staff_fixture(owner.company, :agent, %{name: "Esi Marsh"})
    customer = customer_fixture(owner.company)
    chat = taken_chat_fixture(customer, scope(agent), "Hello \"you\" \u{1F33F}", "Rae")
    {:ok, _} = Chats.send_from_staff(scope(agent), chat, text("Hi Rae"))
    {:ok, _} = Chats.add_note(scope(agent), chat, %{client_id: Ecto.UUID.generate(), body: "VIP"})
    {:ok, chat} = Chats.get_chat(scope(agent), chat.id)
    {:ok, chat} = Assignments.close(scope(agent), chat)
    {:ok, _} = Chats.rate(customer, chat.version, %{good: true, comment: "Kind"})
    {:ok, _} = Companies.save_reply(scope(owner), %{"name" => "Thanks", "body" => "Thank you"})

    {:ok, _} =
      Companies.invite(scope(owner), %{"email" => unique_email(), "role" => "agent"})

    SampleHistory.add(
      owner.company,
      [owner.id, agent.id],
      60,
      ~U[2026-10-01 00:00:00.000000Z],
      ~U[2026-11-30 00:00:00.000000Z],
      unfinished: true,
      seed: 7
    )

    %{owner: owner, agent: agent, customer: customer, chat: chat}
  end

  test "the copy holds every row, no secret, and nothing of another company" do
    ctx = busy_company()
    other = owner_fixture(%{company: "Other Ltd"})
    chat_fixture(customer_fixture(other.company), scope(other), "Not yours")

    text = ctx.owner |> scope() |> CompanyData.export() |> Enum.map_join(&IO.iodata_to_binary/1)
    data = Jason.decode!(text)

    chats = data["chats"]
    count = &(chats |> Enum.map(fn chat -> length(chat[&1]) end) |> Enum.sum())

    copied = %{
      "users" => length(data["staff"]),
      "invitations" => length(data["invitations"]),
      "saved_replies" => length(data["saved_replies"]),
      "staff_actions" => length(data["activity"]),
      "chats" => length(chats),
      "messages" => count.("messages"),
      "chat_notes" => count.("notes"),
      "chat_events" => count.("moves"),
      "chat_ratings" => count.("ratings")
    }

    assert copied == rows_of(ctx.owner.company_id)
    assert copied["chats"] > 50

    chat = Enum.find(chats, &(&1["id"] == ctx.chat.id))
    assert %{"customer_name" => "Rae", "status" => "closed"} = chat
    assert ["Hello \"you\" \u{1F33F}", "Hi Rae"] == Enum.map(chat["messages"], & &1["text"])
    assert [%{"text" => "VIP"}] = chat["notes"]
    assert [%{"good" => true, "comment" => "Kind"}] = chat["ratings"]

    refute text =~ "Not yours"
    refute text =~ "Other Ltd"
    refute text =~ "hash"
    refute text =~ ctx.owner.hashed_password
  end

  test "deleting a company leaves nothing of it, and nothing else changes" do
    ctx = busy_company()
    session = Accounts.create_session(ctx.agent)
    other = owner_fixture()
    chat_fixture(customer_fixture(other.company), scope(other))
    before = rows_of(other.company_id)

    owner = scope(ctx.owner)
    assert {:error, :wrong_password} = Companies.delete_company(owner, "wrong", "Fern House")
    assert {:error, :wrong_name} = Companies.delete_company(owner, valid_password(), "Fern")

    assert {:error, :not_allowed} =
             Companies.delete_company(scope(ctx.agent), valid_password(), "Fern House")

    Companies.subscribe_hours(ctx.owner.company_id)
    assert {:ok, _} = Companies.delete_company(owner, valid_password(), " Fern House ")
    assert_receive :company_deleted

    refute Repo.get(Company, ctx.owner.company_id)
    assert Enum.all?(rows_of(ctx.owner.company_id), fn {_table, count} -> count == 0 end)
    refute Accounts.get_user_by_session_token(session)
    assert rows_of(other.company_id) == before
  end

  test "deleting a chat leaves only its number in the log" do
    ctx = busy_company()
    id = ctx.chat.id
    Chats.subscribe(ctx.customer)
    Chats.subscribe_inbox(scope(ctx.owner))

    assert {:error, :not_allowed} = Chats.delete(scope(ctx.agent), ctx.chat)
    assert {:error, :not_found} = Chats.delete(scope(owner_fixture()), ctx.chat)
    assert {:ok, _} = Chats.delete(scope(ctx.owner), ctx.chat)
    assert {:error, :not_found} = Chats.delete(scope(ctx.owner), ctx.chat)
    assert_receive :deleted
    assert_receive {:deleted, ^id}

    for schema <- [Message, Note, Event, Rating],
        do: refute(Repo.exists?(from r in schema, where: r.chat_id == ^id))

    refute Repo.get(Chat, id)
    {[entry | _], _} = Activity.list(scope(ctx.owner))
    assert %{kind: :deleted_chat, detail: detail} = entry
    assert detail == "chat #{id}"

    # The customer can write again, and that is a new chat from number 1.
    {:ok, message} = Chats.send_from_customer(ctx.customer, text("Me again"))
    assert message.seq == 1 and message.chat_id != id
  end
end
