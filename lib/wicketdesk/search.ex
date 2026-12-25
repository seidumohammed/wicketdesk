defmodule Wicketdesk.Search do
  @moduledoc """
  Finds a company's chats by what was written, by name, contact or tag.

  Every query starts from the company, and each word may be only the start of
  the word that was written.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.Scope
  alias Wicketdesk.Chats.{Chat, Message, Note}
  alias Wicketdesk.Repo

  @most 50
  @longest 200
  # Marks around the found words. They never reach the page.
  @start "\u0002"
  @stop "\u0003"

  def most, do: @most

  @doc """
  Chats that match, newest match first, as `%{chat, kind, at, parts}`.

  `kind` is `:message`, `:note`, `:name` or `:tag`. `parts` is a piece of the
  text as `{:found, text}` and `{:text, text}`.
  """
  def chats(%Scope{} = scope, text) do
    text = text |> to_string() |> String.replace("\0", "") |> String.slice(0, @longest)

    case String.trim(text) do
      "" ->
        []

      text ->
        hits =
          written(Message, :message, scope, text) ++
            written(Note, :note, scope, text) ++ names(scope, text)

        latest =
          hits
          |> Enum.sort_by(& &1.at, {:desc, DateTime})
          |> Enum.uniq_by(& &1.chat_id)
          |> Enum.take(@most)

        with_chats(scope, latest)
    end
  end

  @doc "Chats with this tag, newest first."
  def tagged(%Scope{company: company}, tag) do
    tag = String.replace(tag, "\0", "")

    Repo.all(
      from c in Chat,
        where: c.company_id == ^company.id and fragment("? @> ARRAY[?]::varchar[]", c.tags, ^tag),
        order_by: [desc: c.last_message_at, desc: c.id],
        limit: @most,
        preload: :agent
    )
    |> Enum.map(&%{chat: &1, kind: :tag, at: &1.last_message_at, parts: []})
  end

  # The newest match in each chat. The text is cut out afterwards, only for
  # the ones that are shown.
  defp written(schema, kind, %Scope{company: company}, text) do
    case query(text) do
      nil ->
        []

      words ->
        newest =
          from m in schema,
            where: m.company_id == ^company.id,
            where:
              fragment(
                "words @@ (to_tsquery('simple', ?) || websearch_to_tsquery('simple', ?))",
                ^words,
                ^text
              ),
            distinct: m.chat_id,
            order_by: [asc: m.chat_id, desc: m.id],
            select: %{chat_id: m.chat_id, at: m.inserted_at, body: m.body}

        options = "StartSel=#{@start}, StopSel=#{@stop}, MaxWords=24, MinWords=12"

        # `log: false` keeps what people search for out of the logs.
        Repo.all(
          from(m in subquery(newest),
            order_by: [desc: m.at],
            limit: @most,
            select: %{
              chat_id: m.chat_id,
              at: m.at,
              text:
                fragment(
                  "ts_headline('simple', ?, to_tsquery('simple', ?) || websearch_to_tsquery('simple', ?), ?)",
                  m.body,
                  ^words,
                  ^text,
                  ^options
                )
            }
          ),
          log: false
        )
        |> Enum.map(&%{chat_id: &1.chat_id, at: &1.at, kind: kind, parts: parts(&1.text)})
    end
  end

  # Only letters and digits get through, so the text cannot break the query.
  defp query(text) do
    case Regex.scan(~r/[\p{L}\p{M}\p{N}]+/u, text) do
      [] -> nil
      words -> Enum.map_join(words, " & ", fn [word] -> word <> ":*" end)
    end
  end

  defp names(%Scope{company: company}, text) do
    like = "%" <> String.replace(text, ~r/([\\%_])/, "\\\\\\1") <> "%"

    Repo.all(
      from(c in Chat,
        where: c.company_id == ^company.id,
        where:
          ilike(c.customer_name, ^like) or ilike(c.customer_contact, ^like) or
            fragment("? = ANY(?)", ^String.downcase(text), c.tags),
        order_by: [desc: c.last_message_at],
        limit: @most,
        select: %{chat_id: c.id, at: c.last_message_at, kind: :name, parts: []}
      ),
      log: false
    )
  end

  defp with_chats(%Scope{company: company}, hits) do
    ids = Enum.map(hits, & &1.chat_id)

    chats =
      from(c in Chat, where: c.id in ^ids and c.company_id == ^company.id, preload: :agent)
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    for hit <- hits, chat = chats[hit.chat_id], do: Map.put(hit, :chat, chat)
  end

  defp parts(text) do
    text
    |> String.split(@start)
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {text, 0} ->
        [{:text, text}]

      {text, _} ->
        case String.split(text, @stop, parts: 2) do
          [found, rest] -> [{:found, found}, {:text, rest}]
          [rest] -> [{:text, rest}]
        end
    end)
    |> Enum.reject(&match?({_, ""}, &1))
  end
end
