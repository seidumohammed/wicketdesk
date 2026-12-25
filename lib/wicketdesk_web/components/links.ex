defmodule WicketdeskWeb.Links do
  @moduledoc """
  Makes web addresses in a message clickable.

  Only addresses that start with `http://` or `https://` count. Everything is
  escaped here, so a message can never add its own HTML. The rules are the
  same as in `assets/js/chat/links.ts`.
  """

  @doc "The message as safe HTML."
  def linked(text), do: {:safe, text |> split() |> Enum.map(&html/1)}

  defp html({:text, text}), do: escape(text)

  defp html({:link, address}) do
    address = escape(address)

    [~s(<a href="), address, ~s(" target="_blank" rel="noopener noreferrer nofollow">)] ++
      [address, "</a>"]
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  @doc "Splits text into `{:text, text}` and `{:link, address}` parts."
  def split(text) do
    ~r{https?://[^\s<>"]+}i
    |> Regex.split(text, include_captures: true)
    |> Enum.flat_map(&part/1)
    |> Enum.reject(&match?({:text, ""}, &1))
  end

  defp part(part) do
    # A full stop after an address ends the sentence, not the address.
    address = String.replace(part, ~r/[.,;:!?'")\]]+$/, "")

    with true <- part =~ ~r{\Ahttps?://}i,
         {:ok, %URI{host: host}} when host not in [nil, ""] <- URI.new(address) do
      [link: address, text: String.replace_prefix(part, address, "")]
    else
      _ -> [text: part]
    end
  end
end
