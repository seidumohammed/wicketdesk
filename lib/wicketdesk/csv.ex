defmodule Wicketdesk.CSV do
  @moduledoc """
  Makes files that Excel and other spreadsheets can open.

  A cell that starts with `=`, `+`, `-` or `@` would run as a formula. Names
  and comments come from strangers, so those get an apostrophe in front.
  """

  # Tells Excel that the text is UTF-8, so accents are right.
  @mark "\uFEFF"

  def encode(rows), do: [@mark | Enum.map(rows, &row/1)]

  defp row(cells), do: [cells |> Enum.map(&cell/1) |> Enum.intersperse(","), "\r\n"]

  defp cell(nil), do: ""
  defp cell(number) when is_number(number), do: to_string(number)

  defp cell(text) do
    text = to_string(text)
    text = if text =~ ~r/\A\s*[=+\-@]|\A[\t\r]/u, do: "'" <> text, else: text

    if text =~ ~r/[",\r\n]/,
      do: [?", String.replace(text, ~s("), ~s("")), ?"],
      else: text
  end
end
