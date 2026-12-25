defmodule Wicketdesk.ChatsRaceTest do
  @moduledoc "Messages sent at the same moment."
  use ExUnit.Case, async: false

  import Wicketdesk.AccountsFixtures
  import Wicketdesk.ChatsFixtures
  import Wicketdesk.RaceHelpers

  alias Wicketdesk.Chats

  @rounds 5

  test "messages sent together get different numbers with no gaps" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        staff = scope(owner)
        customer = customer_fixture(owner.company)
        chat = outside_sandbox(fn -> taken_chat_fixture(customer, staff) end)

        results =
          at_the_same_time(
            for i <- 1..4,
                fun <- [
                  fn -> Chats.send_from_customer(customer, text("c#{i}")) end,
                  fn -> Chats.send_from_staff(staff, chat, text("s#{i}")) end
                ],
                do: fun
          )

        assert Enum.sort(for {:ok, message} <- results, do: message.seq) == Enum.to_list(2..9)
      end)
    end
  end

  test "one message sent twice at once is saved once" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        customer = customer_fixture(owner.company)
        outside_sandbox(fn -> chat_fixture(customer, scope(owner)) end)
        message = text("Once")
        send = fn -> Chats.send_from_customer(customer, message) end

        assert [{:ok, first}, {:ok, second}] = at_the_same_time([send, send])
        assert first.id == second.id
      end)
    end
  end

  test "two tabs that start at once share one chat" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        customer = customer_fixture(owner.company)

        results =
          at_the_same_time(
            for i <- 1..2, do: fn -> Chats.send_from_customer(customer, text("tab #{i}")) end
          )

        assert [{:ok, first}, {:ok, second}] = results
        assert first.chat_id == second.chat_id
        assert Enum.sort([first.seq, second.seq]) == [1, 2]
      end)
    end
  end
end
