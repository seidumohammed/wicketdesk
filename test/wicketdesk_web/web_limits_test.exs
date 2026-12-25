defmodule WicketdeskWeb.WebLimitsTest do
  @moduledoc "Limits on the pages and on the customer's connection."
  use WicketdeskWeb.ConnCase, async: false

  import Phoenix.ChannelTest,
    only: [assert_reply: 3, socket: 3, subscribe_and_join: 3]

  import Phoenix.LiveViewTest, except: [assert_reply: 2, assert_reply: 3]
  import Wicketdesk.LimitHelpers

  alias Wicketdesk.{Chats, Token}
  alias WicketdeskWeb.CustomerSocket

  defp try_password(conn, email, password),
    do: post(conn, ~p"/sign-in", %{"user" => %{"email" => email, "password" => password}})

  test "guessing passwords stops, even with the right one at the end", %{conn: conn} do
    set_limit(:sign_in, {3, 86_400})
    owner = owner_fixture()

    for _ <- 1..3, do: assert(conn |> try_password(owner.email, "wrong") |> html_response(200))

    refused = try_password(conn, owner.email, valid_password())
    assert html_response(refused, 429) =~ "Too many tries"
    # Changing the letters does not give more tries.
    assert conn |> try_password(String.upcase(owner.email), "wrong") |> html_response(429)

    # Someone else at the same address can still sign in, and it clears theirs.
    other = owner_fixture()

    for _ <- 1..4,
        do: assert(conn |> try_password(other.email, valid_password()) |> redirected_to())
  end

  test "one address cannot try many accounts", %{conn: conn} do
    set_limit(:sign_in_address, {2, 86_400})
    results = for i <- 1..3, do: try_password(conn, "p#{i}@x.example", "wrong").status
    assert results == [200, 200, 429]
  end

  test "sign-ups, password changes and demos are limited", %{conn: conn} do
    set_limit(:register, {0, 86_400})
    assert conn |> post(~p"/register", %{}) |> redirected_to() == ~p"/register"

    set_limit(:password, {0, 86_400})
    signed_in = sign_in(conn, owner_fixture())
    assert signed_in |> put(~p"/account", %{"user" => %{}}) |> redirected_to() == ~p"/account"

    set_limit(:demo, {0, 86_400})
    assert conn |> post(~p"/demo") |> redirected_to() == ~p"/"
    assert Wicketdesk.Repo.aggregate(Wicketdesk.Companies.Company, :count) >= 1
  end

  test "a closed server takes no sign-ups", %{conn: conn} do
    Application.put_env(:wicketdesk, :registration_open, false)
    on_exit(fn -> Application.put_env(:wicketdesk, :registration_open, true) end)

    assert conn |> get(~p"/register") |> redirected_to() == ~p"/"
    assert conn |> post(~p"/register", %{}) |> redirected_to() == ~p"/"
    refute conn |> get(~p"/") |> html_response(200) =~ ~s(href="/register")
  end

  defp open(owner, address) do
    {token, _} = Token.new()

    CustomerSocket
    |> socket(nil, %{address: address})
    |> subscribe_and_join("chat", %{
      "key" => owner.company.chat_key,
      "token" => token,
      "after" => 0
    })
  end

  defp send_message(socket),
    do:
      Phoenix.ChannelTest.push(socket, "send", %{
        "id" => Ecto.UUID.generate(),
        "body" => "Hi",
        "name" => ""
      })

  test "a customer who writes too fast is told how long to wait" do
    set_limit(:chat_message, {2, 86_400})
    owner = owner_fixture()
    {:ok, _, socket} = open(owner, "1")

    for _ <- 1..2 do
      ref = send_message(socket)
      assert_reply ref, :ok, _
    end

    ref = send_message(socket)
    assert_reply ref, :error, %{reason: "too_many", seconds: seconds}
    assert seconds > 0
  end

  test "new tokens do not give one address more chats" do
    set_limit(:new_chat, {1, 86_400})
    owner = owner_fixture()

    {:ok, _, first} = open(owner, "1")
    ref = send_message(first)
    assert_reply ref, :ok, _
    # Carrying on in the same chat is fine.
    ref = send_message(first)
    assert_reply ref, :ok, _

    {:ok, _, second} = open(owner, "1")
    ref = send_message(second)
    assert_reply ref, :error, %{reason: "too_many"}

    {:ok, _, elsewhere} = open(owner, "2")
    ref = send_message(elsewhere)
    assert_reply ref, :ok, _
    assert length(Chats.list_chats(scope(owner))) == 2
  end

  test "connecting again and again is limited, and so is everything else" do
    owner = owner_fixture()
    set_limit(:chat_event, {0, 86_400})
    {:ok, _, socket} = open(owner, "1")
    ref = Phoenix.ChannelTest.push(socket, "catch_up", %{"after" => 0})
    assert_reply ref, :error, %{reason: "too_many"}

    set_limit(:chat_open, {0, 86_400})
    assert {:error, %{reason: "too_many"}} = open(owner, "1")
  end

  test "a full demo keeps the reply that was not sent", %{conn: conn} do
    {:ok, owner} = Wicketdesk.Demo.start()
    [chat | _] = Chats.list_chats(scope(owner))
    set_limit(:demo_message, {0, 86_400})

    {:ok, view, _} = conn |> sign_in(owner) |> live(~p"/inbox/#{chat}")
    html = view |> form("#reply-form-#{chat.id}", reply: %{body: "Hello"}) |> render_submit()
    assert html =~ "This demo has reached its limit"
    assert has_element?(view, "textarea", "Hello")
  end
end
