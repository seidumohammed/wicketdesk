defmodule Wicketdesk.Companies do
  @moduledoc """
  Companies, their staff and invitations.

  Changes to staff take the company's row lock first and then read the
  person making the change again. Two owners who try to remove each other at
  the same moment therefore go one after the other, and the second is refused.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts
  alias Wicketdesk.Accounts.{Roles, Scope, User}
  alias Wicketdesk.Companies.{Company, Invitation, SavedReply, Website}
  alias Wicketdesk.{Activity, Assignments, CompanyData, Repo, Token}

  @invitation_days 7
  @most_websites 10

  ## Live updates

  def subscribe(%Scope{company: company}), do: subscribe(company.id)

  def subscribe(company_id),
    do: Phoenix.PubSub.subscribe(Wicketdesk.PubSub, topic(company_id))

  @doc "Call this only after the database has saved the change."
  def announce(company_id) do
    Phoenix.PubSub.broadcast(Wicketdesk.PubSub, topic(company_id), :company_changed)
  end

  defp topic(company_id), do: "company:#{company_id}"

  ## Companies

  @doc "Creates a company and its first owner together, or neither."
  def register_company(attrs) do
    company = Company.changeset(%Company{}, attrs["company"] || %{})

    # The password is hashed here, before the transaction, and only if the
    # company half is right.
    owner =
      User.registration_changeset(%User{role: :owner}, attrs["owner"] || %{},
        hash_password: company.valid?
      )

    Repo.transact(fn ->
      with {:ok, company} <- Repo.insert(company),
           {:ok, owner} <-
             owner |> Ecto.Changeset.put_change(:company_id, company.id) |> Repo.insert() do
        {:ok, %{owner | company: company}}
      end
    end)
  end

  def get_company(%Scope{company: company}), do: Repo.get!(Company, company.id)

  def update_company(%Scope{} = scope, attrs),
    do: edit(scope, :changed_company, &Company.changeset(&1, attrs))

  @doc "Changes the opening hours and the words shown while closed."
  def update_hours(%Scope{} = scope, attrs),
    do: edit(scope, :changed_hours, &Company.hours_changeset(&1, attrs))

  defp edit(scope, kind, change) do
    result =
      as_active_staff(scope, fn actor ->
        if Roles.can_edit_company?(actor.role),
          do: scope |> get_company() |> change.() |> save_logged(actor, kind),
          else: {:error, :not_allowed}
      end)

    with {:ok, company} <- result do
      announce(company.id)
      Phoenix.PubSub.broadcast(Wicketdesk.PubSub, hours_topic(company.id), {:hours, company})
    end

    result
  end

  # Saves a change and writes it in the log, unless nothing is different.
  defp save_logged(changeset, actor, kind, opts \\ []) do
    with {:ok, record} <- Repo.insert_or_update(changeset) do
      if changeset.changes != %{}, do: Activity.record!(actor, kind, opts)
      {:ok, record}
    end
  end

  @doc """
  Deletes the company for good, with its staff and chats.

  Only an owner may do this, with their password and the company's name.
  Everyone's open pages are closed.
  """
  def delete_company(%Scope{user: user} = scope, password, name) do
    if User.valid_password?(user, password) do
      result =
        as_active_staff(scope, fn actor ->
          company = get_company(scope)

          cond do
            not Roles.can_manage_data?(actor.role) -> {:error, :not_allowed}
            String.trim(name) != company.name -> {:error, :wrong_name}
            true -> {:ok, {all_sessions(scope), CompanyData.delete!(company)}}
          end
        end)

      with {:ok, {sessions, company}} <- result do
        Accounts.disconnect_live(sessions)
        # It finds nothing and stops.
        Assignments.Router.notify(company.id)
        Phoenix.PubSub.broadcast(Wicketdesk.PubSub, hours_topic(company.id), :company_deleted)
        {:ok, company}
      end
    else
      {:error, :wrong_password}
    end
  end

  defp all_sessions(scope),
    do: Enum.flat_map(list_staff(scope), &Accounts.list_session_hashes(&1.id))

  @doc """
  Follows the opening hours only. Sends `{:hours, company}`, or
  `:company_deleted`.

  Customers use this. They do not need to hear about every change to staff.
  """
  def subscribe_hours(company_id),
    do: Phoenix.PubSub.subscribe(Wicketdesk.PubSub, hours_topic(company_id))

  defp hours_topic(company_id), do: "hours:#{company_id}"

  ## Saved replies

  @most_replies 100

  def list_saved_replies(%Scope{company: company}) do
    Repo.all(
      from r in SavedReply,
        where: r.company_id == ^company.id,
        order_by: [fragment("lower(?)", r.name), r.id]
    )
  end

  def get_saved_reply(%Scope{} = scope, id), do: fetch(SavedReply, scope, id)

  @doc "Adds a saved reply, or changes the one given."
  def save_reply(%Scope{} = scope, reply \\ %SavedReply{}, attrs) do
    edit_replies(scope, fn actor ->
      if reply.id do
        with {:ok, reply} <- fetch(SavedReply, scope, reply.id),
             do: reply |> SavedReply.changeset(attrs) |> save_reply_logged(actor)
      else
        changeset = SavedReply.changeset(%SavedReply{company_id: scope.company.id}, attrs)

        if length(list_saved_replies(scope)) >= @most_replies,
          do: {:error, :full},
          else: save_reply_logged(changeset, actor)
      end
    end)
  end

  defp save_reply_logged(changeset, actor) do
    name = Ecto.Changeset.get_field(changeset, :name)
    save_logged(changeset, actor, :saved_reply, detail: name)
  end

  def delete_saved_reply(%Scope{} = scope, id) do
    edit_replies(scope, fn actor ->
      with {:ok, reply} <- fetch(SavedReply, scope, id),
           {:ok, reply} <- Repo.delete(reply) do
        Activity.record!(actor, :deleted_reply, detail: reply.name)
        {:ok, reply}
      end
    end)
  end

  defp edit_replies(scope, fun) do
    result =
      as_active_staff(scope, fn actor ->
        if Roles.can_edit_saved_replies?(actor.role),
          do: fun.(actor),
          else: {:error, :not_allowed}
      end)

    with {:ok, _} <- result, do: announce(scope.company.id)
    result
  end

  ## Websites that may show the chat box

  def most_websites, do: @most_websites

  @doc "Approves a website. Only owners may do this."
  def add_website(%Scope{} = scope, text) do
    change_websites(scope, fn websites ->
      with {:ok, website} <- Website.clean(text) do
        cond do
          website in websites -> {:error, "is already on the list"}
          length(websites) >= @most_websites -> {:error, "cannot be added. The list is full"}
          true -> {:ok, websites ++ [website]}
        end
      end
    end)
  end

  def remove_website(%Scope{} = scope, website) do
    change_websites(scope, &{:ok, List.delete(&1, website)})
  end

  # The list is read while the company is locked, so two people adding at once
  # do not undo each other.
  defp change_websites(scope, change) do
    as_active_staff(scope, fn actor ->
      company = get_company(scope)

      with true <- Roles.can_edit_websites?(actor.role) || {:error, :not_allowed},
           {:ok, websites} <- change.(company.websites) do
        # One website is added or removed at a time.
        [{kind, website}] =
          Enum.map(websites -- company.websites, &{:added_website, &1}) ++
            Enum.map(company.websites -- websites, &{:removed_website, &1}) ++
            if(websites == company.websites, do: [{nil, nil}], else: [])

        company
        |> Ecto.Changeset.change(websites: websites)
        |> save_logged(actor, kind, detail: website)
      end
    end)
  end

  ## Staff

  def list_staff(%Scope{company: company}) do
    Repo.all(
      from u in User,
        where: u.company_id == ^company.id,
        order_by: [desc: is_nil(u.deactivated_at), asc: u.name, asc: u.id]
    )
  end

  def change_role(%Scope{} = scope, user_id, role) do
    update_staff(scope, user_id, fn actor, target ->
      cond do
        not Roles.can_change_roles?(actor.role) -> {:error, :not_allowed}
        role not in Enum.map(Roles.all(), &to_string/1) -> {:error, :not_allowed}
        true -> {:ok, %{role: String.to_existing_atom(role)}}
      end
      |> keep_an_owner(target)
    end)
  end

  @doc """
  Turns an account off. The person is signed out everywhere.

  Accounts are never deleted, because past chats will point to them.
  """
  def turn_off(%Scope{} = scope, user_id) do
    update_staff(scope, user_id, fn actor, target ->
      cond do
        actor.id == target.id -> {:error, :yourself}
        not Roles.can_manage?(actor.role, target.role) -> {:error, :not_allowed}
        true -> {:ok, %{deactivated_at: target.deactivated_at || DateTime.utc_now(:second)}}
      end
      |> keep_an_owner(target)
    end)
    |> release_chats()
  end

  # Their customers go back to the queue. If the server stops right here, the
  # router does it the next time it looks.
  defp release_chats({:ok, user} = result) do
    Assignments.release_departed(user.company_id)
    Assignments.Router.notify(user.company_id)
    result
  end

  defp release_chats(error), do: error

  def turn_on(%Scope{} = scope, user_id) do
    update_staff(scope, user_id, fn actor, target ->
      if Roles.can_manage?(actor.role, target.role),
        do: {:ok, %{deactivated_at: nil}},
        else: {:error, :not_allowed}
    end)
  end

  defp update_staff(scope, user_id, decide) do
    result =
      as_active_staff(scope, fn actor ->
        with {:ok, target} <- fetch(User, scope, user_id),
             {:ok, changes} <- decide.(actor, target),
             changeset = Ecto.Changeset.change(target, changes),
             {kind, detail} = staff_change(changeset),
             {:ok, updated} <-
               save_logged(changeset, actor, kind, target_id: target.id, detail: detail) do
          {:ok, {updated, end_old_access(updated, target)}}
        end
      end)

    with {:ok, {updated, sessions}} <- result do
      Accounts.disconnect_live(sessions)
      announce(scope.company.id)
      {:ok, updated}
    end
  end

  defp staff_change(%{changes: %{role: role}}), do: {:changed_role, to_string(role)}
  defp staff_change(%{changes: %{deactivated_at: nil}}), do: {:turned_on, nil}
  defp staff_change(_changeset), do: {:turned_off, nil}

  # Someone who loses rights must not keep them through an open page or an
  # invitation they sent earlier.
  defp end_old_access(updated, before) do
    if updated.deactivated_at || updated.role != before.role do
      Repo.update_all(
        from(i in open_invitations(), where: i.invited_by_id == ^updated.id),
        set: [cancelled_at: DateTime.utc_now(:second)]
      )
    end

    if updated.deactivated_at,
      do: Accounts.delete_all_sessions(updated.id),
      else: Accounts.list_session_hashes(updated.id)
  end

  defp keep_an_owner({:ok, changes}, %User{role: :owner, deactivated_at: nil} = target) do
    still_owner? = Map.get(changes, :role, :owner) == :owner and !changes[:deactivated_at]

    another_owner? =
      Repo.exists?(
        from u in User,
          where: u.company_id == ^target.company_id and u.id != ^target.id,
          where: u.role == :owner and is_nil(u.deactivated_at)
      )

    if still_owner? or another_owner?, do: {:ok, changes}, else: {:error, :last_owner}
  end

  defp keep_an_owner(decision, _target), do: decision

  ## Invitations

  def change_invitation(%Scope{user: user}, attrs \\ %{}) do
    Invitation.changeset(%Invitation{}, attrs, Roles.manageable(user.role))
  end

  def list_open_invitations(%Scope{company: company}) do
    Repo.all(
      from i in open_invitations(),
        where: i.company_id == ^company.id,
        where: i.expires_at > ^DateTime.utc_now(),
        order_by: [asc: i.inserted_at, asc: i.id],
        preload: :invited_by
    )
  end

  @doc """
  Invites someone and returns `{:ok, {invitation, token}}`.

  The token is not stored, so this is the only time the link can be shown.
  Inviting the same address again replaces the earlier link.
  """
  def invite(%Scope{} = scope, attrs) do
    {token, token_hash} = Token.new()

    result =
      as_active_staff(scope, fn actor ->
        changeset =
          %Invitation{
            company_id: scope.company.id,
            invited_by_id: actor.id,
            token_hash: token_hash,
            expires_at: DateTime.add(DateTime.utc_now(:second), @invitation_days, :day)
          }
          |> Invitation.changeset(attrs, Roles.manageable(actor.role))
          |> refuse_current_staff(scope)

        with {:ok, new} <- Ecto.Changeset.apply_action(changeset, :insert),
             :ok <- replace_open_invitation(scope, actor, new.email) do
          save_logged(changeset, actor, :invited, detail: new.email)
        end
      end)

    with {:ok, invitation} <- result do
      announce(scope.company.id)
      {:ok, {invitation, token}}
    end
  end

  defp refuse_current_staff(changeset, scope) do
    email = Ecto.Changeset.get_field(changeset, :email)

    on_team? =
      changeset.valid? and
        Repo.exists?(
          from u in User, where: u.company_id == ^scope.company.id and u.email == ^email
        )

    if on_team?,
      do: Ecto.Changeset.add_error(changeset, :email, "is already on your team"),
      else: changeset
  end

  # A manager must not cancel an owner's invitation by inviting the same
  # address as an agent.
  defp replace_open_invitation(scope, actor, email) do
    earlier =
      Repo.one(
        from i in open_invitations(),
          where: i.company_id == ^scope.company.id and i.email == ^email
      )

    cond do
      is_nil(earlier) -> :ok
      Roles.can_manage?(actor.role, earlier.role) -> cancel(earlier)
      true -> {:error, :not_allowed}
    end
  end

  def cancel_invitation(%Scope{} = scope, invitation_id) do
    result =
      as_active_staff(scope, fn actor ->
        with {:ok, invitation} <- fetch(open_invitations(), scope, invitation_id),
             true <- Roles.can_manage?(actor.role, invitation.role) || {:error, :not_allowed},
             :ok <- cancel(invitation) do
          Activity.record!(actor, :cancelled_invitation, detail: invitation.email)
          {:ok, invitation}
        end
      end)

    with {:ok, _invitation} <- result, do: announce(scope.company.id)
    result
  end

  # The conditions are repeated in the update, because the person may accept
  # the invitation at the same moment.
  defp cancel(invitation) do
    {count, _} =
      Repo.update_all(from(i in open_invitations(), where: i.id == ^invitation.id),
        set: [cancelled_at: DateTime.utc_now(:second)]
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @doc "Finds a usable invitation by its link token, with the company."
  def get_invitation_by_token(token) when is_binary(token) do
    token |> usable_invitation() |> preload(:company) |> Repo.one()
  end

  def get_invitation_by_token(_token), do: nil

  @doc "Creates the invited person's account and uses up the invitation."
  def accept_invitation(token, attrs) when is_binary(token) do
    with %Invitation{} = invitation <- get_invitation_by_token(token) || {:error, :not_found},
         # Hashed before the transaction, so the slow part holds no locks.
         user = new_member(invitation, attrs),
         {:ok, user} <- use_up(token, user) do
      announce(user.company_id)
      {:ok, user}
    end
  end

  # Company, role and email come from the invitation, never from the form.
  defp new_member(invitation, attrs) do
    User.registration_changeset(
      %User{company_id: invitation.company_id, role: invitation.role},
      Map.put(attrs, "email", invitation.email)
    )
  end

  # Looks at the invitation again with its row locked, because it may have
  # been used or cancelled since the first look.
  defp use_up(token, user) do
    Repo.transact(fn ->
      with %Invitation{} = invitation <-
             token |> usable_invitation() |> lock("FOR UPDATE") |> Repo.one() ||
               {:error, :not_found},
           {:ok, user} <- Repo.insert(user),
           {:ok, _} <-
             invitation
             |> Ecto.Changeset.change(accepted_at: DateTime.utc_now(:second))
             |> Repo.update() do
        Activity.record!(user, :joined)
        {:ok, user}
      end
    end)
  end

  defp usable_invitation(token) do
    from i in open_invitations(),
      where: i.token_hash == ^Token.fingerprint(token),
      where: i.expires_at > ^DateTime.utc_now()
  end

  defp open_invitations do
    from i in Invitation, where: is_nil(i.accepted_at) and is_nil(i.cancelled_at)
  end

  ## Shared checks

  # The scope may be minutes old if a page was left open. The lock and the
  # second look make sure the person still has the rights they had then.
  defp as_active_staff(%Scope{company: company, user: user}, fun) do
    Repo.transact(fn ->
      Repo.one!(
        from c in Company, where: c.id == ^company.id, select: c.id, lock: "FOR NO KEY UPDATE"
      )

      case Repo.get_by(User, id: user.id, company_id: company.id) do
        %User{deactivated_at: nil} = actor -> fun.(actor)
        _ -> {:error, :not_allowed}
      end
    end)
  end

  # Another company's record gives the same answer as one that does not exist.
  defp fetch(query, %Scope{company: company}, id) do
    with {:ok, id} when not is_nil(id) <- Ecto.Type.cast(:id, id),
         %{} = record <- Repo.get_by(query, id: id, company_id: company.id) do
      {:ok, record}
    else
      _ -> {:error, :not_found}
    end
  end
end
