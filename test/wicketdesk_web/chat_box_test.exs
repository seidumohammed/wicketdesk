defmodule WicketdeskWeb.ChatBoxTest do
  use WicketdeskWeb.ConnCase, async: true

  alias Wicketdesk.Companies

  defp frames(conn) do
    [policy] = get_resp_header(conn, "content-security-policy")
    [_, frames] = Regex.run(~r/frame-ancestors ([^;]*)/, policy)
    frames
  end

  test "only approved websites may show the chat box", %{conn: conn} do
    owner = owner_fixture()
    other = owner_fixture()
    {:ok, _} = Companies.add_website(scope(owner), "shop.example")

    ours = get(conn, ~p"/embed/#{owner.company.chat_key}")
    assert html_response(ours, 200) =~ "Test Company"
    assert frames(ours) == "'self' https://shop.example"
    assert get_resp_header(ours, "set-cookie") == []

    # One company's websites do nothing for another company.
    assert conn |> get(~p"/embed/#{other.company.chat_key}") |> frames() == "'self'"
  end

  test "no website may show any other page", %{conn: conn} do
    owner = owner_fixture()
    {:ok, _} = Companies.add_website(scope(owner), "shop.example")
    signed_in = sign_in(conn, owner)

    assert conn |> get(~p"/") |> frames() == "'none'"
    assert conn |> get(~p"/chat/#{owner.company.chat_key}") |> frames() == "'none'"
    assert signed_in |> get(~p"/inbox") |> frames() == "'none'"
    assert signed_in |> get(~p"/company") |> frames() == "'none'"
  end

  test "an unknown company gives nothing", %{conn: conn} do
    for key <- [Ecto.UUID.generate(), "nope"] do
      conn = get(conn, ~p"/embed/#{key}")
      assert html_response(conn, 404)
      assert frames(conn) == "'none'"
    end
  end

  test "the server says it is up without the database", %{conn: conn} do
    assert conn |> get(~p"/health") |> text_response(200) == "ok"
  end
end
