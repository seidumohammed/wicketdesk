defmodule WicketdeskWeb.CompanyWebsitesTest do
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "an owner adds and removes a website, and mistakes are explained", %{conn: conn} do
    owner = owner_fixture()
    {:ok, view, html} = conn |> sign_in(owner) |> live(~p"/company")
    assert html =~ owner.company.chat_key

    add = fn address ->
      view |> form("#website-form", website: %{address: address}) |> render_submit()
    end

    refute add.("https://*.example") =~ "https://*.example</span>"

    assert has_element?(
             view,
             "#website-form .error, #website-form [role=alert], #website-form [aria-invalid]"
           )

    assert add.("Shop.example") =~ "https://shop.example"
    refute view |> element("button", "Remove") |> render_click() =~ "https://shop.example"
  end

  test "a manager sees the list but cannot change it", %{conn: conn} do
    manager = staff_fixture(owner_fixture().company, :manager)
    {:ok, view, html} = conn |> sign_in(manager) |> live(~p"/company")
    assert html =~ "Only owners can change this list."
    refute has_element?(view, "#website-form")

    assert render_hook(view, "add_website", %{"website" => %{"address" => "a.example"}}) =~
             "Only owners can change this list."

    assert Wicketdesk.Companies.get_company(scope(manager)).websites == []
  end
end
