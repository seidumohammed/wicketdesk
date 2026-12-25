defmodule WicketdeskWeb.CompanyDataPagesTest do
  use WicketdeskWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Wicketdesk.ChatsFixtures
  import Wicketdesk.LimitHelpers

  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Repo

  setup %{conn: conn} do
    owner = owner_fixture(%{company: "Fern House"})
    %{owner: owner, signed_in: sign_in(conn, owner)}
  end

  test "only owners reach the page", %{conn: conn, owner: owner} do
    for role <- [:manager, :agent] do
      signed_in = sign_in(conn, staff_fixture(owner.company, role))
      assert signed_in |> get(~p"/company/data") |> redirected_to() == ~p"/inbox"

      for path <- [~p"/company/data/download", ~p"/company/data/delete"] do
        params = %{"password" => valid_password(), "name" => "Fern House"}
        assert signed_in |> post(path, params) |> redirected_to() == ~p"/inbox"
      end
    end

    assert Repo.get(Company, owner.company_id)
    assert conn |> get(~p"/company/data") |> redirected_to() == ~p"/sign-in"
  end

  test "the download needs the password and is a JSON file", %{signed_in: conn, owner: owner} do
    chat_fixture(customer_fixture(owner.company), scope(owner), "Is it open?")

    for params <- [%{}, %{"password" => "wrong"}, %{"password" => ["x"]}] do
      refused = post(conn, ~p"/company/data/download", params)
      assert html_response(refused, 422) =~ "The password is not right."
    end

    done = post(conn, ~p"/company/data/download", %{"password" => valid_password()})
    assert %{"company" => %{"name" => "Fern House"}, "chats" => [_]} = json_response(done, 200)
    assert ["attachment; filename=" <> _] = get_resp_header(done, "content-disposition")
    assert ["no-store"] = get_resp_header(done, "cache-control")

    set_limit(:download, {0, 86_400})
    refused = post(conn, ~p"/company/data/download", %{"password" => valid_password()})
    assert html_response(refused, 422) =~ "Too many tries"
    assert conn |> get(~p"/reports/chats.csv") |> redirected_to() == ~p"/reports"
  end

  test "deleting the company signs everyone out", %{conn: conn, signed_in: signed_in} do
    wrong = %{"password" => valid_password(), "name" => "Fern"}

    assert signed_in |> post(~p"/company/data/delete", wrong) |> html_response(422) =~
             "not the company&#39;s name"

    right = %{"password" => valid_password(), "name" => "Fern House"}
    gone = post(signed_in, ~p"/company/data/delete", right)
    assert redirected_to(gone) == ~p"/"
    assert gone |> get(~p"/") |> html_response(200) =~ "Fern House and all its data are deleted."
    assert signed_in |> get(~p"/inbox") |> redirected_to() == ~p"/sign-in"
    assert conn |> post(~p"/sign-in", %{}) |> html_response(200)
  end

  test "deleting a chat moves everyone off it", %{conn: conn, signed_in: signed_in, owner: owner} do
    chat = chat_fixture(customer_fixture(owner.company), scope(owner))
    agent = staff_fixture(owner.company, :agent)
    {:ok, theirs, html} = conn |> sign_in(agent) |> live(~p"/inbox/#{chat}")
    refute html =~ "Delete for good"

    # Hiding the button is not the protection.
    assert render_click(theirs, "delete_chat") =~ "This chat was not deleted."

    {:ok, view, _html} = live(signed_in, ~p"/inbox/#{chat}")
    view |> element("#delete-chat-#{chat.id} button", "Delete for good") |> render_click()

    for page <- [view, theirs] do
      assert_patch(page, ~p"/inbox")
      html = render(page)
      assert html =~ "This chat was deleted."
      refute html =~ "/inbox/#{chat.id}"
    end
  end

  test "the privacy page is open to everyone and says what is true here", %{conn: conn} do
    html = conn |> get(~p"/privacy") |> html_response(200)
    assert html =~ "for 7 days"
    assert html =~ "have not given a contact"

    Application.put_env(:wicketdesk, :contact_email, "help@desk.example")
    on_exit(fn -> Application.put_env(:wicketdesk, :contact_email, nil) end)
    assert conn |> get(~p"/privacy") |> html_response(200) =~ "mailto:help@desk.example"

    assert conn |> get(~p"/") |> html_response(200) =~ ~s(href="/privacy")
  end
end
