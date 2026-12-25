defmodule WicketdeskWeb.OldPageTest do
  @moduledoc "Buttons on a page whose sign-in has changed since it was opened."
  use WicketdeskWeb.ConnCase

  # The test helpers skip the check for forged forms, so it is turned on here.
  defp press(conn, method, path, token, params \\ %{}) do
    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> dispatch(@endpoint, method, path, Map.put(params, "_csrf_token", token))
  end

  defp sign_in_with(conn, owner, token) do
    user = %{"email" => owner.email, "password" => valid_password()}
    press(conn, :post, "/sign-in", token, %{"user" => user})
  end

  defp token(conn) do
    [_, token] = Regex.run(~r/name="csrf-token" content="([^"]+)"/, html_response(conn, 200))
    token
  end

  setup %{conn: conn} do
    owner = owner_fixture()
    page = get(conn, ~p"/sign-in")
    started = sign_in_with(page, owner, token(page))
    inbox = get(started, ~p"/inbox")
    %{owner: owner, started: started, inbox: inbox, token: token(inbox)}
  end

  test "signing out works from the page as it was opened", %{inbox: inbox, token: token} do
    assert inbox |> press(:delete, "/sign-out", token) |> redirected_to() == "/"
  end

  test "two pages opened at once after signing in both work", %{started: started} do
    first = get(started, ~p"/inbox")
    second = get(started, ~p"/team")

    # The browser keeps the cookie of whichever answer came last.
    ended = press(second, :delete, "/sign-out", token(first))
    assert ended |> get(~p"/") |> html_response(200) =~ "Create your desk"
  end

  test "two pages opened at once after signing out both work", ctx do
    ended = press(ctx.inbox, :delete, "/sign-out", ctx.token)
    first = get(ended, ~p"/sign-in")
    second = get(ended, ~p"/")
    assert second |> sign_in_with(ctx.owner, token(first)) |> redirected_to() == "/inbox"
  end

  test "pressing Sign out twice goes home", %{inbox: inbox, token: token} do
    ended = press(inbox, :delete, "/sign-out", token)
    assert ended |> press(:delete, "/sign-out", token) |> redirected_to() == "/"
  end

  test "a forged sign-out does not sign anyone out", %{inbox: inbox} do
    refused = press(inbox, :delete, "/sign-out", "forged")
    assert redirected_to(refused) == "/"
    back = get(refused, ~p"/")
    assert redirected_to(back) == "/inbox"
    assert back |> get(~p"/inbox") |> html_response(200) =~ "out of date"
  end

  test "a forged form changes nothing", %{conn: conn, owner: owner} do
    refused = conn |> get(~p"/sign-in") |> sign_in_with(owner, "forged")
    assert redirected_to(refused) == "/"
    assert refused |> get(~p"/") |> html_response(200) =~ "out of date"
    assert refused |> get(~p"/inbox") |> redirected_to() == "/sign-in"
  end
end
