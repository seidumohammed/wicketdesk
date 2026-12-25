# The server under test. `load/run.sh` starts it. See load/README.md.
#
# It makes one company with many agents, and measures itself once a second.
# When the customers have finished, it compares every screen with the database.

import Ecto.Query

alias Wicketdesk.Accounts.User
alias Wicketdesk.Chats.{Chat, Message}
alias Wicketdesk.{Companies, Password, Repo}

agents = String.to_integer(System.fetch_env!("LOAD_AGENTS"))
customers = String.to_integer(System.fetch_env!("LOAD_CUSTOMERS"))
folder = System.fetch_env!("LOAD_FOLDER")
file = &Path.join(folder, &1)

# The live settings, but only this computer may connect.
Application.load(:wicketdesk)
Logger.configure(level: :info)
settings = Application.fetch_env!(:wicketdesk, WicketdeskWeb.Endpoint)
http = Keyword.put(settings[:http], :ip, {127, 0, 0, 1})

Application.put_env(
  :wicketdesk,
  WicketdeskWeb.Endpoint,
  Keyword.merge(settings, http: http, server: true)
)

{:ok, _} = Application.ensure_all_started(:wicketdesk)

# What follows deletes everything, so it accepts only this database.
%{rows: [["wicketdesk_load"]]} = Repo.query!("SELECT current_database()")
Repo.query!("TRUNCATE companies CASCADE")

password = 24 |> :crypto.strong_rand_bytes() |> Base.encode64()

{:ok, owner} =
  Companies.register_company(%{
    "company" => %{"name" => "Load Test", "chat_limit" => "20"},
    "owner" => %{"name" => "Owner", "email" => "owner@load.invalid", "password" => password}
  })

now = DateTime.utc_now(:second)
hash = Password.hash(password)

staff =
  for i <- 1..agents do
    %{
      name: "Agent#{i}",
      email: "agent#{i}@load.invalid",
      role: :agent,
      hashed_password: hash,
      company_id: owner.company_id,
      inserted_at: now,
      updated_at: now
    }
  end

Repo.insert_all(User, staff)

File.write!(
  file.("setup.json"),
  Jason.encode!(%{
    key: owner.company.chat_key,
    password: password,
    emails: Enum.map(staff, & &1.email)
  })
)

defmodule Watch do
  def until(file, on_second, samples \\ [], last \\ nil) do
    {runtime, _} = :erlang.statistics(:runtime)
    clock = System.monotonic_time(:millisecond)

    # How many processor cores were busy, on average, since the last look.
    cores = if last, do: (runtime - elem(last, 0)) / max(clock - elem(last, 1), 1)

    sample = %{
      at: System.os_time(:millisecond),
      cores: cores && Float.round(cores, 2),
      memory_mb: div(:erlang.memory(:total), 1_048_576),
      processes: :erlang.system_info(:process_count)
    }

    on_second.()

    if File.exists?(file) do
      Enum.reverse(samples)
    else
      Process.sleep(1000)
      until(file, on_second, [sample | samples], {runtime, clock})
    end
  end
end

# The measuring has a connection of its own. It must not wait behind the
# work it measures, or take a place from it.
{:ok, meter} =
  Repo.config()
  |> Keyword.take([:hostname, :port, :username, :password, :database])
  |> Postgrex.start_link()

# Tells the test who has which chat, once all of them are given out.
tell_who = fn ->
  unless File.exists?(file.("chats.json")) do
    %{rows: rows} =
      Postgrex.query!(
        meter,
        """
        SELECT c.id, c.customer_name, u.email::text
        FROM chats c JOIN users u ON u.id = c.agent_id WHERE c.status = 'assigned'
        """,
        []
      )

    if length(rows) == customers do
      chats = for [id, name, email] <- rows, do: %{id: id, customer: name, agent: email}
      File.write!(file.("chats.tmp"), Jason.encode!(chats))
      File.rename!(file.("chats.tmp"), file.("chats.json"))
    end
  end
end

samples = Watch.until(file.("result.json"), tell_who)
result = file.("result.json") |> File.read!() |> Jason.decode!()

saved =
  Repo.all(
    from m in Message,
      join: c in Chat,
      on: c.id == m.chat_id,
      order_by: [c.id, m.seq],
      select: {c.customer_name, [m.seq, m.body]}
  )
  |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

texts = for {_, messages} <- saved, [_seq, body] <- messages, do: body
sent = result["sent"]

wrong_screens =
  Enum.count(result["screens"], fn {customer, screen} -> screen != (saved[customer] || []) end)

report =
  result
  |> Map.drop(["sent", "screens"])
  |> Map.merge(%{
    "messages_sent" => length(sent),
    "messages_saved" => length(texts),
    "lost" => length(sent -- texts),
    "repeated" => length(texts) - length(Enum.uniq(texts)),
    "screens_checked" => map_size(result["screens"]),
    "screens_that_differ_from_the_database" => wrong_screens,
    "server" => %{
      "most_cores" => samples |> Enum.map(&(&1.cores || 0)) |> Enum.max(),
      "most_memory_mb" => samples |> Enum.map(& &1.memory_mb) |> Enum.max(),
      "most_processes" => samples |> Enum.map(& &1.processes) |> Enum.max(),
      "schedulers" => System.schedulers_online()
    },
    "samples" => samples
  })

File.write!(file.("report.json"), Jason.encode!(report, pretty: true))
