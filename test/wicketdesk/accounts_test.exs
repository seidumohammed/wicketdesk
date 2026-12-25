defmodule Wicketdesk.AccountsTest do
  use Wicketdesk.DataCase, async: true

  alias Wicketdesk.Accounts
  alias Wicketdesk.Accounts.{Session, User}

  describe "signing in" do
    test "works with the right password, whatever the case of the email" do
      owner = owner_fixture(email: "olive@example.test")

      assert %User{id: id} =
               Accounts.get_user_by_email_and_password("Olive@Example.test", valid_password())

      assert id == owner.id
    end

    test "gives the same answer for a wrong password, an unknown email and a turned-off account" do
      owner = owner_fixture()

      off =
        owner.company
        |> staff_fixture(:agent)
        |> change(deactivated_at: DateTime.utc_now(:second))
        |> Repo.update!()

      assert Accounts.get_user_by_email_and_password(owner.email, "wrong password here") == nil

      assert Accounts.get_user_by_email_and_password("nobody@example.test", valid_password()) ==
               nil

      assert Accounts.get_user_by_email_and_password(off.email, valid_password()) == nil
    end
  end

  describe "sessions" do
    test "the database holds only a fingerprint of the token" do
      token = Accounts.create_session(owner_fixture())
      session = Repo.one!(Session)

      refute session.token_hash == token
      assert session.token_hash == :crypto.hash(:sha256, token)
    end

    test "a session ends after 7 days" do
      token = Accounts.create_session(owner_fixture())
      assert Accounts.get_user_by_session_token(token)

      old = DateTime.add(DateTime.utc_now(:second), -Accounts.session_days(), :day)
      Repo.update_all(Session, set: [inserted_at: old])
      refute Accounts.get_user_by_session_token(token)
    end

    test "a deleted session stops working" do
      token = Accounts.create_session(owner_fixture())
      Accounts.delete_session(token)
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "changing a password" do
    test "needs the current password" do
      owner = owner_fixture()

      assert {:error, changeset} =
               Accounts.update_password(owner, "not this one", %{"password" => "another long one"})

      assert %{current_password: ["is not correct"]} = errors_on(changeset)
    end

    test "ends every session" do
      owner = owner_fixture()
      token = Accounts.create_session(owner)

      assert {:ok, {_user, [_hash]}} =
               Accounts.update_password(owner, valid_password(), %{
                 "password" => "another long one"
               })

      refute Accounts.get_user_by_session_token(token)
      assert Accounts.get_user_by_email_and_password(owner.email, "another long one")
    end

    test "refuses a short password" do
      assert {:error, changeset} =
               Accounts.update_password(owner_fixture(), valid_password(), %{
                 "password" => "short"
               })

      assert %{password: [_]} = errors_on(changeset)
    end
  end

  test "a password is stored with its own salt and rounds" do
    alias Wicketdesk.Password
    first = Password.hash("the same password")

    refute first == Password.hash("the same password")
    assert Password.valid?("the same password", first)
    refute Password.valid?("the same passwore", first)

    # A published test value for PBKDF2-SHA512, one round.
    salt = Base.encode64("salt")

    known =
      Base.decode16!(
        "867F70CF1ADE02CFF3752599A3A53DC4AF34C7A669815AE5D513554E1C8CF252" <>
          "C02D470A285A0501BAD999BFE943C08F050235D7D68B1DA55E63F73B60A57FCE"
      )

    assert Password.valid?("password", "$pbkdf2-sha512$1$#{salt}$#{Base.encode64(known)}")
  end

  test "passwords never appear when a user is printed" do
    refute inspect(owner_fixture()) =~ "pbkdf2"
  end
end
