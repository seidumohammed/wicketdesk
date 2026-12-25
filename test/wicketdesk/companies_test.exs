defmodule Wicketdesk.CompaniesTest do
  use Wicketdesk.DataCase, async: true

  alias Wicketdesk.{Accounts, Companies}
  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Companies.{Company, Invitation}

  defp invite!(scope, email \\ unique_email(), role \\ "agent") do
    {:ok, {invitation, token}} = Companies.invite(scope, %{"email" => email, "role" => role})
    {invitation, token}
  end

  defp join(token, attrs \\ %{}) do
    Companies.accept_invitation(
      token,
      Map.merge(%{"name" => "New Person", "password" => valid_password()}, attrs)
    )
  end

  setup do
    owner = owner_fixture()
    manager = staff_fixture(owner.company, :manager)
    agent = staff_fixture(owner.company, :agent)
    %{owner: owner, manager: manager, agent: agent, other: owner_fixture(company: "Other")}
  end

  describe "creating a company" do
    test "a mistake in the owner's details leaves no company behind" do
      before = Repo.aggregate(Company, :count)

      assert {:error, %{data: %User{}}} =
               Companies.register_company(%{
                 "company" => %{"name" => "Half Made"},
                 "owner" => %{"name" => "A", "email" => "not an email", "password" => "x"}
               })

      assert Repo.aggregate(Company, :count) == before
    end

    test "role and company cannot be set through the form", %{other: other} do
      {:ok, owner} =
        Companies.register_company(%{
          "company" => %{"name" => "Mine"},
          "owner" => %{
            "name" => "A",
            "email" => unique_email(),
            "password" => valid_password(),
            "role" => "agent",
            "company_id" => other.company_id
          }
        })

      assert owner.role == :owner
      refute owner.company_id == other.company_id
    end
  end

  describe "keeping companies apart" do
    test "lists show only the person's own company", ctx do
      invite!(scope(ctx.other))

      ids = ctx.owner |> scope() |> Companies.list_staff() |> Enum.map(& &1.id)
      assert Enum.sort(ids) == Enum.sort([ctx.owner.id, ctx.manager.id, ctx.agent.id])
      assert Companies.list_open_invitations(scope(ctx.owner)) == []
    end

    test "another company's people cannot be changed, and look as if they do not exist", ctx do
      intruder = scope(ctx.other)

      assert Companies.turn_off(intruder, ctx.agent.id) == {:error, :not_found}
      assert Companies.turn_on(intruder, ctx.agent.id) == {:error, :not_found}
      assert Companies.change_role(intruder, ctx.agent.id, "owner") == {:error, :not_found}
      assert Companies.turn_off(intruder, -1) == {:error, :not_found}
      assert Companies.turn_off(intruder, "nonsense") == {:error, :not_found}

      assert %User{role: :agent, deactivated_at: nil} = Repo.get!(User, ctx.agent.id)
    end

    test "another company's invitation cannot be cancelled", ctx do
      {invitation, token} = invite!(scope(ctx.owner))

      assert Companies.cancel_invitation(scope(ctx.other), invitation.id) == {:error, :not_found}
      assert Companies.get_invitation_by_token(token)
    end

    test "updates go to the person's own company only", ctx do
      Companies.subscribe(scope(ctx.other))
      invite!(scope(ctx.owner))
      refute_receive :company_changed, 50

      invite!(scope(ctx.other))
      assert_receive :company_changed
    end

    test "the database refuses an invitation that mixes two companies", ctx do
      mixed = %Invitation{
        company_id: ctx.owner.company_id,
        invited_by_id: ctx.other.id,
        email: unique_email(),
        role: :agent,
        token_hash: "x",
        expires_at: DateTime.utc_now(:second)
      }

      assert_raise Ecto.ConstraintError, fn -> Repo.insert(mixed) end
    end
  end

  describe "roles" do
    test "a manager may turn off agents, but not managers or owners", ctx do
      manager = scope(ctx.manager)
      second = staff_fixture(ctx.owner.company, :manager)

      assert {:ok, %{deactivated_at: %DateTime{}}} = Companies.turn_off(manager, ctx.agent.id)
      assert {:ok, %{deactivated_at: nil}} = Companies.turn_on(manager, ctx.agent.id)
      assert Companies.turn_off(manager, second.id) == {:error, :not_allowed}
      assert Companies.turn_off(manager, ctx.owner.id) == {:error, :not_allowed}
    end

    test "only owners change roles", ctx do
      assert Companies.change_role(scope(ctx.manager), ctx.agent.id, "manager") ==
               {:error, :not_allowed}

      assert Companies.change_role(scope(ctx.agent), ctx.agent.id, "owner") ==
               {:error, :not_allowed}

      assert {:ok, %{role: :manager}} =
               Companies.change_role(scope(ctx.owner), ctx.agent.id, "manager")

      assert Companies.change_role(scope(ctx.owner), ctx.agent.id, "admin") ==
               {:error, :not_allowed}
    end

    test "agents cannot invite, turn anyone off or edit the company", ctx do
      agent = scope(ctx.agent)

      assert {:error, changeset} =
               Companies.invite(agent, %{"email" => unique_email(), "role" => "agent"})

      assert %{role: [_]} = errors_on(changeset)
      assert Companies.turn_off(agent, ctx.manager.id) == {:error, :not_allowed}
      assert Companies.update_company(agent, %{"name" => "Mine now"}) == {:error, :not_allowed}
    end

    test "a page left open does not keep old rights", ctx do
      stale = scope(ctx.manager)
      {:ok, _} = Companies.change_role(scope(ctx.owner), ctx.manager.id, "agent")

      assert Companies.turn_off(stale, ctx.agent.id) == {:error, :not_allowed}
      assert Companies.update_company(stale, %{"name" => "X"}) == {:error, :not_allowed}
    end

    test "there is always an owner", ctx do
      owner = scope(ctx.owner)
      assert Companies.change_role(owner, ctx.owner.id, "agent") == {:error, :last_owner}
      assert Companies.turn_off(owner, ctx.owner.id) == {:error, :yourself}

      second = staff_fixture(ctx.owner.company, :owner)
      assert {:ok, _} = Companies.change_role(owner, ctx.owner.id, "agent")
      assert Companies.change_role(scope(second), second.id, "agent") == {:error, :last_owner}
    end
  end

  describe "turning an account off" do
    test "signs the person out and cancels invitations they sent", ctx do
      session = Accounts.create_session(ctx.manager)
      {_invitation, link} = invite!(scope(ctx.manager))

      {:ok, _} = Companies.turn_off(scope(ctx.owner), ctx.manager.id)

      refute Accounts.get_user_by_session_token(session)
      assert join(link) == {:error, :not_found}
    end

    test "losing a role also cancels invitations", ctx do
      {_invitation, link} = invite!(scope(ctx.manager))
      {:ok, _} = Companies.change_role(scope(ctx.owner), ctx.manager.id, "agent")
      assert join(link) == {:error, :not_found}
    end
  end

  describe "invitations" do
    test "the invitation decides the company, role and email, not the form", ctx do
      {invitation, token} = invite!(scope(ctx.owner))

      assert {:ok, user} =
               join(token, %{
                 "email" => "someone.else@example.test",
                 "role" => "owner",
                 "company_id" => ctx.other.company_id
               })

      assert user.email == invitation.email
      assert user.role == :agent
      assert user.company_id == ctx.owner.company_id
    end

    test "a link works once", ctx do
      {_invitation, token} = invite!(scope(ctx.owner))
      assert {:ok, _} = join(token)
      assert join(token) == {:error, :not_found}
    end

    test "a mistake in the form does not use up the link", ctx do
      {_invitation, token} = invite!(scope(ctx.owner))
      assert {:error, %Ecto.Changeset{}} = join(token, %{"password" => "short"})
      assert {:ok, _} = join(token)
    end

    test "a link stops working after its end date", ctx do
      {invitation, token} = invite!(scope(ctx.owner))
      invitation |> change(expires_at: DateTime.utc_now(:second)) |> Repo.update!()

      refute Companies.get_invitation_by_token(token)
      assert join(token) == {:error, :not_found}
      assert Companies.list_open_invitations(scope(ctx.owner)) == []
    end

    test "inviting again replaces the earlier link", ctx do
      email = unique_email()
      {_, first} = invite!(scope(ctx.owner), email)
      {_, second} = invite!(scope(ctx.owner), String.upcase(email))

      refute Companies.get_invitation_by_token(first)
      assert Companies.get_invitation_by_token(second)
    end

    test "a manager cannot replace or cancel an owner's invitation", ctx do
      email = unique_email()
      {invitation, token} = invite!(scope(ctx.owner), email, "owner")
      manager = scope(ctx.manager)

      assert Companies.invite(manager, %{"email" => email, "role" => "agent"}) ==
               {:error, :not_allowed}

      assert Companies.cancel_invitation(manager, invitation.id) == {:error, :not_allowed}
      assert Companies.get_invitation_by_token(token)
    end

    test "managers can invite agents only", ctx do
      assert {:error, changeset} =
               Companies.invite(scope(ctx.manager), %{
                 "email" => unique_email(),
                 "role" => "manager"
               })

      assert %{role: ["is not one you can invite"]} = errors_on(changeset)
    end

    test "someone already on the team is not invited again", ctx do
      assert {:error, changeset} =
               Companies.invite(scope(ctx.owner), %{"email" => ctx.agent.email})

      assert %{email: ["is already on your team"]} = errors_on(changeset)
    end

    test "inviting does not reveal that an address belongs to another company", ctx do
      assert {:ok, {_, token}} =
               Companies.invite(scope(ctx.owner), %{"email" => ctx.other.email})

      assert {:error, changeset} = join(token)
      assert %{email: ["already has an account"]} = errors_on(changeset)
    end

    test "the database holds only a fingerprint of the link", ctx do
      {invitation, token} = invite!(scope(ctx.owner))
      assert Repo.get!(Invitation, invitation.id).token_hash == :crypto.hash(:sha256, token)
    end
  end

  test "time zones must be real", ctx do
    owner = scope(ctx.owner)
    assert {:ok, _} = Companies.update_company(owner, %{"time_zone" => "Africa/Accra"})
    assert {:error, changeset} = Companies.update_company(owner, %{"time_zone" => "Mars/Base"})
    assert %{time_zone: ["is not known"]} = errors_on(changeset)

    for zone <- Wicketdesk.TimeZones.all(), do: assert({:ok, _} = DateTime.now(zone))
  end
end
