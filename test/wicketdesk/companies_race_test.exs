defmodule Wicketdesk.CompaniesRaceTest do
  @moduledoc "Two people changing the same company at the same moment."
  use ExUnit.Case, async: false

  import Ecto.Query
  import Wicketdesk.AccountsFixtures
  import Wicketdesk.RaceHelpers

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.{Companies, Repo}

  @rounds 10

  test "two owners who remove each other cannot leave the company without one" do
    for _ <- 1..@rounds do
      with_company(fn first ->
        second = outside_sandbox(fn -> staff_fixture(first.company, :owner) end)

        results =
          at_the_same_time([
            fn -> Companies.turn_off(scope(first), second.id) end,
            fn -> Companies.turn_off(scope(second), first.id) end
          ])

        assert Enum.count(results, &match?({:ok, _}, &1)) == 1

        owners =
          from u in User,
            where: u.company_id == ^first.company_id,
            where: u.role == :owner and is_nil(u.deactivated_at)

        assert outside_sandbox(fn -> Repo.aggregate(owners, :count) end) == 1
      end)
    end
  end

  test "one link used twice at once makes one account" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        {:ok, {_, token}} =
          outside_sandbox(fn ->
            Companies.invite(scope(owner), %{"email" => unique_email(), "role" => "agent"})
          end)

        join = fn ->
          Companies.accept_invitation(token, %{"name" => "P", "password" => valid_password()})
        end

        results = at_the_same_time([join, join])
        assert Enum.count(results, &match?({:ok, _}, &1)) == 1
        assert {:error, :not_found} in results
      end)
    end
  end

  test "inviting one address twice at once leaves one open link" do
    for _ <- 1..@rounds do
      with_company(fn owner ->
        email = unique_email()
        invite = fn -> Companies.invite(scope(owner), %{"email" => email}) end

        assert [{:ok, _}, {:ok, _}] = at_the_same_time([invite, invite])

        open = outside_sandbox(fn -> Companies.list_open_invitations(scope(owner)) end)
        assert length(open) == 1
      end)
    end
  end
end
