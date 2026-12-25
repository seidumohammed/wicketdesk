defmodule Wicketdesk.PasswordResetRaceTest do
  @moduledoc "One emailed link, used by several people at the same moment."
  use ExUnit.Case, async: false

  import Wicketdesk.RaceHelpers

  alias Wicketdesk.Accounts.PasswordReset
  alias Wicketdesk.{Accounts, Repo, Token}

  test "only one of them sets the password" do
    with_company(fn owner ->
      for _round <- 1..3 do
        {token, hash} = Token.new()

        outside_sandbox(fn ->
          Repo.insert!(%PasswordReset{user_id: owner.id, token_hash: hash})
        end)

        passwords = for i <- 1..4, do: "a long password, number #{i}"

        results =
          at_the_same_time(
            for password <- passwords do
              fn -> Accounts.reset_password(token, %{"password" => password}) end
            end
          )

        assert Enum.count(results, &match?({:ok, _}, &1)) == 1
        assert Enum.count(results, &(&1 == {:error, :not_found})) == 3
      end
    end)
  end
end
