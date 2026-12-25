defmodule Wicketdesk.Demo do
  @moduledoc """
  Private demo copies.

  Each visitor gets their own made-up company, so nobody sees what another
  visitor types. A copy is deleted after an hour, or when the visitor ends it.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Scope, Session, User}
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Customer
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Demo.Cleaner
  alias Wicketdesk.{Limits, Repo, Token}

  # Any fixed number. It makes new demos go one at a time, so that two cannot
  # both take the last place.
  @lock 7_301_225

  @staff [{"Esi Lark", :owner}, {"Priya Fenn", :agent}, {"Jonah Vale", :agent}]

  @chats [
    {"Mina",
     [
       customer: "Hello, my fern has brown tips. Am I watering it too much?",
       staff: "Hi Mina. Brown tips usually mean dry air. Is it near a radiator?",
       customer: "Yes, right above one!"
     ]},
    {"Leo",
     [
       customer: "Do you deliver on Saturdays?",
       staff: "We do, before noon. You can choose the day when you pay."
     ]}
  ]

  @prepared [
    {"Ama", "Which plants are safe for cats?"},
    {"Tomas", "My order arrived with a broken pot. What should I do?"},
    {"Rosa", "How often should I water a snake plant?"},
    {"Idris", "Can I change the delivery address on my order?"},
    {"Wen", "Do you sell pots with a drainage hole?"}
  ]

  def demo?(%Company{demo_ends_at: ends_at}), do: not is_nil(ends_at)

  @doc "Creates a copy and returns its owner, or `{:error, :full}`."
  def start do
    %{most: most, minutes: minutes} = Application.fetch_env!(:wicketdesk, :demo)
    ends_at = DateTime.add(DateTime.utc_now(:second), minutes, :minute)

    result =
      Repo.transact(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock])

        if Repo.aggregate(all(), :count) < most,
          do: {:ok, create(ends_at)},
          else: {:error, :full}
      end)

    with {:ok, owner} <- result do
      Cleaner.watch(owner.company)
      {:ok, owner}
    end
  end

  defp create(ends_at) do
    company =
      Repo.insert!(%Company{
        name: "Bramble & Co",
        time_zone: "Europe/London",
        demo_ends_at: ends_at
      })

    [owner | _] = for person <- @staff, do: add_person(company, person)

    for {name, messages} <- @chats, do: add_chat(owner, name, messages)
    owner
  end

  # Nobody can sign in to these accounts with a password.
  defp add_person(company, {name, role}) do
    first = name |> String.split() |> hd() |> String.downcase()
    {unique, _} = Token.new()

    user =
      Repo.insert!(%User{
        company_id: company.id,
        name: name,
        role: role,
        email: "#{first}.#{String.slice(unique, 0, 12)}@demo.invalid",
        hashed_password: User.no_password()
      })

    %{user | company: company}
  end

  defp add_chat(owner, name, messages) do
    {_token, hash} = Token.new()
    customer = %Customer{company_id: owner.company_id, token_hash: hash, demo?: true}

    Enum.reduce_while(messages, {:ok, nil}, fn {sender, body}, {:ok, chat_id} ->
      attrs = %{client_id: Ecto.UUID.generate(), body: body, customer_name: name}

      result =
        case sender do
          :customer -> Chats.send_from_customer(customer, attrs)
          :staff -> Chats.send_from_staff(Scope.for_user(owner), chat_id, attrs)
        end

      case result do
        {:ok, message} -> {:cont, {:ok, message.chat_id}}
        error -> {:halt, error}
      end
    end)
  end

  @doc "Lets a made-up customer write in. Only works in a demo."
  def add_customer(%Scope{user: user, company: company}) do
    with true <- demo?(company),
         :ok <- Limits.hit(:demo_customer, company.id) do
      {name, question} = Enum.random(@prepared)
      add_chat(%{user | company: company}, name, customer: question)
    else
      false -> {:error, :not_allowed}
      error -> error
    end
  end

  ## Ending

  @doc "Sends `:demo_ended` when the copy is deleted."
  def subscribe(company_id), do: Phoenix.PubSub.subscribe(Wicketdesk.PubSub, topic(company_id))

  defp topic(company_id), do: "demo:#{company_id}"

  @doc """
  Deletes a copy and everything in it. A real company is never touched.

  Returns the fingerprints of its sessions, whose pages may still be open.
  """
  def remove(company_id) do
    {:ok, {count, hashes}} =
      Repo.transact(fn ->
        hashes =
          Repo.all(
            from s in Session,
              join: u in User,
              on: u.id == s.user_id,
              join: c in subquery(all()),
              on: c.id == u.company_id,
              where: c.id == ^company_id,
              select: s.token_hash
          )

        {count, _} = Repo.delete_all(from c in all(), where: c.id == ^company_id)
        {:ok, {count, hashes}}
      end)

    if count == 1, do: Phoenix.PubSub.broadcast(Wicketdesk.PubSub, topic(company_id), :demo_ended)
    hashes
  end

  @doc "Every copy that has not been deleted yet."
  def list, do: Repo.all(all())

  defp all, do: from(c in Company, where: not is_nil(c.demo_ends_at))
end
