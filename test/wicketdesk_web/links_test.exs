defmodule WicketdeskWeb.LinksTest do
  use ExUnit.Case, async: true

  alias WicketdeskWeb.Links

  defp html(text), do: text |> Links.linked() |> Phoenix.HTML.safe_to_string()

  test "web addresses become links and the sentence stays as it was" do
    assert Links.split("See https://shop.example/a?b=1&c=2. Thanks!") == [
             text: "See ",
             link: "https://shop.example/a?b=1&c=2",
             text: ".",
             text: " Thanks!"
           ]

    assert Links.split("no links\n here ") == [text: "no links\n here "]
  end

  test "nothing else becomes a link, and nothing becomes HTML" do
    for text <- [
          "javascript:alert(1)",
          "data:text/html,x",
          "www.shop.example",
          "https://",
          "//x.example"
        ] do
      assert [text: _] = Links.split(text)
    end

    assert html("<img src=x onerror=alert(1)>") == "&lt;img src=x onerror=alert(1)&gt;"

    tricky = html(~s(https://a.example/"onmouseover="alert\(1\)))
    refute tricky =~ ~s("onmouseover)
    assert html("https://a.example/'x&y") =~ "&#39;x&amp;y"
  end
end
