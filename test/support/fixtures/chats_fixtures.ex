defmodule Wicketdesk.ChatsFixtures do
  @moduledoc "Made-up customers and messages for tests."

  alias Wicketdesk.Assignments
  alias Wicketdesk.Chats
  alias Wicketdesk.Chats.Customer
  alias Wicketdesk.Token

  def customer_fixture(company) do
    {_token, token_hash} = Token.new()
    %Customer{company_id: company.id, token_hash: token_hash}
  end

  def text(body, attrs \\ %{}) do
    Map.merge(%{client_id: Ecto.UUID.generate(), body: body}, attrs)
  end

  @doc "Starts a chat and returns it."
  def chat_fixture(customer, staff, body \\ "Hello", name \\ "Rae") do
    {:ok, message} = Chats.send_from_customer(customer, text(body, %{customer_name: name}))
    {:ok, chat} = Chats.get_chat(staff, message.chat_id)
    chat
  end

  @doc "Starts a chat that `staff` has already taken."
  def taken_chat_fixture(customer, staff, body \\ "Hello", name \\ "Rae") do
    {:ok, chat} = Assignments.take(staff, chat_fixture(customer, staff, body, name))
    chat
  end
end
