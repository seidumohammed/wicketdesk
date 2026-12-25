defmodule Wicketdesk.SampleHistory do
  @moduledoc """
  Makes up past chats, with their moves and ratings.

  Reports need weeks of history, and the app itself can only write messages
  that are sent now. So this writes straight to the tables. It is loaded by
  the sample data script and by the tests of the reports, never by the app.
  """

  alias Wicketdesk.Chats.{Chat, Event, Message, Rating}
  alias Wicketdesk.{Repo, Token}

  @names ~w(Ada Bram Cleo Dov Edie Femi Gus Hana Ivo June Kai Lena Milo Nell Omar Pia)

  @questions [
    "Do you deliver on Sundays?",
    "My order has not arrived yet. Can you check?",
    "Can I return something I bought last week?",
    "Is this in stock in blue?",
    "How do I change my address?",
    "Do you have a gift card?"
  ]

  @comments [
    "Quick and friendly",
    "Solved in two minutes",
    "I had to explain it twice",
    "Great help, thank you"
  ]

  @doc """
  Adds `count` chats that start between two moments.

  With `unfinished: true`, some are still in the queue or with someone. The
  same `seed` always gives the same history.
  """
  def add(company, staff_ids, count, first, last, opts \\ []) do
    :rand.seed(:exsss, opts[:seed] || 1)
    seconds = DateTime.diff(last, first)

    for _ <- 1..count do
      # Most customers write in the daytime.
      start = DateTime.add(first, :rand.uniform(seconds))
      day? = start.hour in 8..18
      start = if day? or chance(25), do: start, else: %{start | hour: 7 + :rand.uniform(11)}
      add_chat(company, staff_ids, Enum.min([start, last], DateTime), last, opts)
    end
  end

  defp add_chat(company, staff_ids, start, last, opts) do
    {_token, token_hash} = Token.new()

    chat =
      Repo.insert!(%Chat{
        company_id: company.id,
        token_hash: token_hash,
        customer_name: if(chance(85), do: Enum.random(@names)),
        queued_at: exact(start),
        tags: if(chance(30), do: [Enum.random(["delivery", "refund", "stock"])], else: [])
      })

    chat = %{at: exact(start), row: chat, staff: staff_ids, seq: 0, version: 0, waiting: nil}
    chat = visit(chat, last, opts)

    # Some customers come back days later, and a few more than once.
    chat =
      Enum.reduce_while(1..3, chat, fn _, chat ->
        back = later(chat, 3_600, 5 * 86_400)

        if chat.status == :closed and chance(25) and DateTime.before?(back.at, last),
          do: {:cont, visit(back, last, opts)},
          else: {:halt, chat}
      end)

    chat.row
    |> Ecto.Changeset.change(
      status: chat.status,
      agent_id: if(chat.status == :assigned, do: chat.agent),
      version: chat.version,
      last_seq: chat.seq,
      last_message_at: chat.last_message_at,
      queued_at: if(chat.status != :closed, do: chat.queued_at),
      waiting_since: if(chat.status != :closed, do: chat.waiting)
    )
    |> Repo.update!()
  end

  defp visit(chat, _last, opts) do
    chat =
      chat
      |> Map.put(:queued_at, chat.at)
      |> message(:customer, Enum.random(@questions))

    closed? = chat.at.hour not in 8..18
    chat = move(chat, :queued, nil, nil, closed?)

    if opts[:unfinished] && chance(10) do
      Map.put(chat, :status, :queued)
    else
      wait = if closed?, do: 12 * 3_600, else: 240
      agent = Enum.random(chat.staff)

      chat
      |> later(2, wait)
      |> move(Enum.random([:assigned, :assigned, :taken]), agent, nil)
      |> talk(chance(93))
      |> finish(opts[:unfinished] && chance(10))
    end
  end

  defp talk(chat, false), do: chat

  defp talk(chat, true) do
    chat = chat |> later(10, 400) |> message(:staff, "Let me look at that for you.")

    chat =
      if chance(12) do
        chat |> later(5, 60) |> move(:passed, Enum.random(chat.staff -- [chat.agent]), chat.agent)
      else
        chat
      end

    Enum.reduce(1..:rand.uniform(3), chat, fn _, chat ->
      chat
      |> later(10, 200)
      |> message(:customer, "Thank you. One more thing.")
      |> later(10, 300)
      |> message(:staff, "Of course, that is done.")
    end)
  end

  defp finish(chat, true), do: Map.put(chat, :status, :assigned)

  defp finish(chat, _) do
    closer = chat.agent
    chat = chat |> later(10, 300) |> move(:closed, nil, closer) |> Map.put(:status, :closed)

    if chance(45) do
      good? = chance(85)

      Repo.insert!(%Rating{
        company_id: chat.row.company_id,
        chat_id: chat.row.id,
        version: chat.version,
        user_id: closer,
        good: good?,
        comment: if(chance(30), do: Enum.random(@comments)),
        inserted_at: chat.at,
        updated_at: chat.at
      })
    end

    chat
  end

  defp message(chat, sender, body) do
    seq = chat.seq + 1

    Repo.insert!(%Message{
      company_id: chat.row.company_id,
      chat_id: chat.row.id,
      sender: sender,
      user_id: if(sender == :staff, do: chat.agent),
      client_id: Ecto.UUID.generate(),
      seq: seq,
      body: body,
      inserted_at: chat.at
    })

    waiting = if sender == :customer, do: chat.waiting || chat.at
    Map.merge(chat, %{seq: seq, waiting: waiting, last_message_at: chat.at})
  end

  defp move(chat, kind, agent, by, closed? \\ false) do
    version = chat.version + 1

    Repo.insert!(%Event{
      company_id: chat.row.company_id,
      chat_id: chat.row.id,
      version: version,
      seq: chat.seq,
      while_closed: closed?,
      kind: kind,
      agent_id: agent,
      by_id: by,
      inserted_at: chat.at
    })

    Map.merge(chat, %{version: version, agent: agent})
  end

  defp later(chat, least, most) do
    microseconds = :rand.uniform((most - least) * 1_000_000) + least * 1_000_000
    %{chat | at: DateTime.add(chat.at, microseconds, :microsecond)}
  end

  defp exact(time), do: %{time | microsecond: {elem(time.microsecond, 0), 6}}
  defp chance(percent), do: :rand.uniform(100) <= percent
end
