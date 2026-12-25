defmodule Wicketdesk.AccountsFixtures do
  @moduledoc "Made-up companies and people for tests."

  alias Wicketdesk.Accounts.{Scope, User}
  alias Wicketdesk.{Companies, Repo}

  def valid_password, do: "a long test password"

  def unique_email, do: "#{Ecto.UUID.generate()}@example.test"

  def owner_fixture(attrs \\ %{}) do
    {:ok, owner} =
      Companies.register_company(%{
        "company" => %{"name" => attrs[:company] || "Test Company"},
        "owner" => %{
          "name" => attrs[:name] || "Olive Owner",
          "email" => attrs[:email] || unique_email(),
          "password" => valid_password()
        }
      })

    owner
  end

  def staff_fixture(company, role, attrs \\ %{}) do
    user =
      %User{company_id: company.id, role: role}
      |> User.registration_changeset(%{
        "name" => attrs[:name] || "Sam Staff",
        "email" => attrs[:email] || unique_email(),
        "password" => valid_password()
      })
      |> Repo.insert!()

    %{user | company: company}
  end

  def scope(user), do: Scope.for_user(user)
end
