# Two made-up companies for development. Safe to run more than once.
#
#     mix run priv/repo/seeds.exs
#
# Every account uses the password below, so this must never run on a public
# server.
import Ecto.Query

alias Wicketdesk.Accounts.{Scope, User}
alias Wicketdesk.Chats.{Chat, Customer}
alias Wicketdesk.Companies.Company
alias Wicketdesk.{Assignments, Chats, Companies, Repo, Token}

if Application.get_env(:wicketdesk, :sample_data) != true do
  raise "Sample data is only for development. See config/dev.exs."
end

password = "wicketdesk-sample"

companies = [
  {"Bramble & Co", "Europe/London", "bramble.example",
   [
     {"Esi Lark", :owner},
     {"Tomas Reed", :manager},
     {"Priya Fenn", :agent},
     {"Jonah Vale", :agent},
     {"Mei Harrow", :agent},
     {"Callum Birch", :agent}
   ]},
  {"Northlight Cycles", "Africa/Accra", "northlight.example",
   [
     {"Kofi Marsh", :owner},
     {"Ingrid Sol", :manager},
     {"Dario Quill", :agent},
     {"Anya Frost", :agent},
     {"Leo Tanner", :agent},
     {"Ruth Okai", :agent}
   ]}
]

for {company_name, time_zone, domain, [{owner_name, :owner} | others]} <- companies do
  email = fn name -> (name |> String.split() |> hd() |> String.downcase()) <> "@" <> domain end

  if Repo.exists?(from u in User, where: u.email == ^email.(owner_name)) do
    IO.puts("#{company_name} is already here")
  else
    {:ok, owner} =
      Companies.register_company(%{
        "company" => %{"name" => company_name, "time_zone" => time_zone},
        "owner" => %{
          "name" => owner_name,
          "email" => email.(owner_name),
          "password" => password
        }
      })

    for {name, role} <- others do
      %User{company_id: owner.company_id, role: role}
      |> User.registration_changeset(%{
        "name" => name,
        "email" => email.(name),
        "password" => password
      })
      |> Repo.insert!()
    end

    IO.puts("Added #{company_name}. Sign in as #{email.(owner_name)}")
  end
end

# A fixed key, so that the shop in examples/shop can use it.
esi = Repo.get_by!(User, email: "esi@bramble.example")

Repo.update_all(from(c in Company, where: c.id == ^esi.company_id),
  set: [
    chat_key: "b4a3b1e0-0000-4000-8000-000000000001",
    websites: ["http://localhost:8071"]
  ]
)

# A few chats, written through the same code as real ones.
chats = [
  {"esi@bramble.example",
   [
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
      ]},
     {nil, [customer: "Which plants are safe for cats?"]}
   ]},
  {"kofi@northlight.example", [{"Ama", [customer: "Can you fix a bent wheel this week?"]}]}
]

# Only the person who has a chat can reply, so take it first.
answer = fn scope, chat_id, attrs ->
  {:ok, chat} = Chats.get_chat(scope, chat_id)
  mine? = chat.agent_id == scope.user.id
  {:ok, chat} = if mine?, do: {:ok, chat}, else: Assignments.take(scope, chat)
  Chats.send_from_staff(scope, chat, attrs)
end

for {email, conversations} <- chats do
  user = User |> Repo.get_by!(email: email) |> Repo.preload(:company)

  unless Repo.exists?(from c in Chat, where: c.company_id == ^user.company_id) do
    for {name, messages} <- conversations do
      {_token, token_hash} = Token.new()
      customer = %Customer{company_id: user.company_id, token_hash: token_hash}

      Enum.reduce(messages, nil, fn {sender, body}, chat_id ->
        attrs = %{client_id: Ecto.UUID.generate(), body: body, customer_name: name}

        {:ok, message} =
          case sender do
            :customer -> Chats.send_from_customer(customer, attrs)
            :staff -> answer.(Scope.for_user(user), chat_id, attrs)
          end

        message.chat_id
      end)
    end

    IO.puts("Added chats for #{user.company.name}")
  end
end

# Three months of made-up history, so the reports have something to show.
Code.require_file("sample_history.ex", __DIR__)

for {email, _conversations} <- chats do
  user = User |> Repo.get_by!(email: email) |> Repo.preload(:company)
  old = DateTime.add(DateTime.utc_now(), -2, :day)

  unless Repo.exists?(
           from c in Chat, where: c.company_id == ^user.company_id and c.last_message_at < ^old
         ) do
    staff = Repo.all(from u in User, where: u.company_id == ^user.company_id, select: u.id)
    now = DateTime.utc_now()

    {:ok, _} =
      Repo.transact(fn ->
        first = DateTime.add(now, -90, :day)
        last = DateTime.add(now, -1, :day)
        {:ok, Wicketdesk.SampleHistory.add(user.company, staff, 300, first, last)}
      end)

    IO.puts("Added past chats for #{user.company.name}")
  end
end
