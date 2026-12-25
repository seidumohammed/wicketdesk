defmodule Wicketdesk.WebsiteTest do
  use Wicketdesk.DataCase, async: true

  alias Wicketdesk.Companies
  alias Wicketdesk.Companies.Website

  test "keeps only the part that browsers compare" do
    for {text, address} <- [
          {"shop.example", "https://shop.example"},
          {"  HTTPS://Shop.Example/plants?page=2#top ", "https://shop.example"},
          {"https://shop.example:8443/", "https://shop.example:8443"},
          {"https://shop.example:443", "https://shop.example"},
          {"xn--caf-dma.example", "https://xn--caf-dma.example"},
          {"http://localhost:8071", "http://localhost:8071"}
        ] do
      assert Website.clean(text) == {:ok, address}
    end
  end

  test "refuses anything that could change the security header or match more sites" do
    for text <- [
          "",
          "*",
          "https://*.example",
          "https:",
          "https://shop.example; script-src *",
          "https://shop.example 'unsafe-inline'",
          "https://shop.example\r\nx-header: 1",
          "shop.example\nother.example",
          "https://a,b.example",
          "https://user@shop.example",
          "javascript://shop.example",
          "data:text/html,hello",
          "ftp://shop.example",
          "http://shop.example",
          "https://203.0.113.7",
          "https://[::1]",
          "https://shop",
          "https://-shop.example",
          "https://shop.example:0",
          "https://shop.example:99999",
          String.duplicate("a", 400) <> ".example",
          nil,
          %{}
        ] do
      assert {:error, message} = Website.clean(text)
      assert is_binary(message)
    end
  end

  test "only owners change the list, and it has a size limit" do
    owner = owner_fixture()
    manager = staff_fixture(owner.company, :manager)

    assert {:error, :not_allowed} = Companies.add_website(scope(manager), "shop.example")

    assert {:ok, %{websites: ["https://shop.example"]}} =
             Companies.add_website(scope(owner), "shop.example")

    assert {:error, :not_allowed} =
             Companies.remove_website(scope(manager), "https://shop.example")

    assert {:error, "is already on the list"} =
             Companies.add_website(scope(owner), "https://SHOP.example/")

    for i <- 2..10, do: {:ok, _} = Companies.add_website(scope(owner), "shop#{i}.example")
    assert {:error, "cannot be added" <> _} = Companies.add_website(scope(owner), "x.example")

    assert {:ok, %{websites: left}} =
             Companies.remove_website(scope(owner), "https://shop.example")

    assert length(left) == 9
  end

  test "the company form cannot change websites" do
    owner = owner_fixture()

    {:ok, company} =
      Companies.update_company(scope(owner), %{
        "name" => "New",
        "websites" => ["https://evil.example"],
        "chat_key" => Ecto.UUID.generate()
      })

    assert %{name: "New", websites: []} = company
    assert company.chat_key == owner.company.chat_key
  end
end
