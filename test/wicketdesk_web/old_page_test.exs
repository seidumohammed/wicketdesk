defmodule WicketdeskWeb.OldPageTest do
  @moduledoc "Buttons on a page whose sign-in has changed since it was opened."
  use WicketdeskWeb.ConnCase

  # The test helpers skip the check for forged forms, so it is turned on here.
  defp press(conn, method, path, token) do
    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> dispatch(@endpoint, method, path, %{"_csrf_token" => token})
  end

  defp token(conn) do
    [_, token] = Regex.run(~r/name="csrf-token" content="([^"]+)"/, html_response(conn, 200))
    token
  end

  setup %{conn: conn} do
    demo = conn |> post(~p"/demo") |> get(~p"/demo")
    %{demo: demo, token: token(demo)}
  end

  test "End demo works from the page as it was opened", %{demo: demo, token: token} do
    assert demo |> press(:delete, "/sign-out", token) |> redirected_to() == "/"
  end

  test "two pages opened at once after a demo starts both work", %{conn: conn} do
    started = post(conn, ~p"/demo")
    first = get(started, ~p"/demo")
    second = get(started, ~p"/demo/shop") |> get(~p"/inbox")

    # The browser keeps the cookie of whichever answer came last.
    ended = press(second, :delete, "/sign-out", token(first))
    assert ended |> get(~p"/") |> html_response(200) =~ "Try the demo"
  end

  test "two pages opened at once after a demo ends both work", %{demo: demo, token: token} do
    ended = press(demo, :delete, "/sign-out", token)
    first = get(ended, ~p"/")
    second = get(ended, ~p"/sign-in")
    assert second |> press(:post, "/demo", token(first)) |> redirected_to() == "/demo"
  end

  test "pressing End demo twice goes home", %{demo: demo, token: token} do
    ended = press(demo, :delete, "/sign-out", token)
    assert ended |> press(:delete, "/sign-out", token) |> redirected_to() == "/"
  end

  test "a forged sign-out does not sign anyone out", %{demo: demo} do
    refused = press(demo, :delete, "/sign-out", "forged")
    assert redirected_to(refused) == "/"
    back = get(refused, ~p"/")
    assert redirected_to(back) == "/demo"
    assert back |> get(~p"/demo") |> html_response(200) =~ "out of date"
  end

  test "a forged form changes nothing", %{demo: demo} do
    before = Wicketdesk.Repo.aggregate(Wicketdesk.Companies.Company, :count)
    ended = delete(demo, ~p"/sign-out")
    refused = press(ended, :post, "/demo", "forged")
    assert redirected_to(refused) == "/"
    assert refused |> get(~p"/") |> html_response(200) =~ "out of date"
    assert Wicketdesk.Repo.aggregate(Wicketdesk.Companies.Company, :count) == before - 1
  end
end
