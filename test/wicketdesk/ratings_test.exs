defmodule Wicketdesk.RatingsTest do
  use Wicketdesk.DataCase, async: true

  import Wicketdesk.ChatsFixtures

  alias Wicketdesk.{Assignments, Chats}
  alias Wicketdesk.Chats.Rating

  setup do
    owner = owner_fixture()
    customer = customer_fixture(owner.company)
    staff = scope(owner)
    chat = taken_chat_fixture(customer, staff)
    %{owner: owner, staff: staff, customer: customer, chat: chat}
  end

  test "only a closed chat can be rated, and only as it is now", ctx do
    good = %{good: true}
    assert Chats.rate(ctx.customer, ctx.chat.version, good) == {:error, :changed}
    {:ok, closed} = Assignments.close(ctx.staff, ctx.chat)
    assert Chats.rate(ctx.customer, ctx.chat.version, good) == {:error, :changed}
    assert {:ok, _} = Chats.rate(ctx.customer, closed.version, good)

    {:ok, _} = Chats.send_from_customer(ctx.customer, text("Again"))
    assert Chats.rate(ctx.customer, closed.version, %{good: false}) == {:error, :changed}
    assert [%{good: true}] = Repo.all(Rating)
  end

  test "changing the answer keeps one rating, for the person who closed it", ctx do
    {:ok, closed} = Assignments.close(ctx.staff, ctx.chat)
    {:ok, _} = Chats.rate(ctx.customer, closed.version, %{good: true, comment: "Fine"})
    {:ok, _} = Chats.rate(ctx.customer, closed.version, %{good: false, comment: ""})

    assert [rating] = Repo.all(Rating)
    assert %{good: false, comment: nil} = rating
    assert rating.user_id == ctx.owner.id
  end

  test "a stranger has no chat to rate, and a long comment is refused", ctx do
    {:ok, closed} = Assignments.close(ctx.staff, ctx.chat)
    stranger = customer_fixture(ctx.owner.company)
    elsewhere = %{ctx.customer | company_id: owner_fixture().company_id}
    assert {:error, :not_found} = Chats.rate(stranger, closed.version, %{good: true})
    assert {:error, :not_found} = Chats.rate(elsewhere, closed.version, %{good: true})

    long = String.duplicate("a", Rating.longest_comment() + 1)
    assert {:error, %{}} = Chats.rate(ctx.customer, closed.version, %{good: true, comment: long})
    assert Repo.all(Rating) == []
  end
end
