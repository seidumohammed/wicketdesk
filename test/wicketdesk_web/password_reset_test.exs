defmodule WicketdeskWeb.PasswordResetTest do
  use WicketdeskWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Wicketdesk.LimitHelpers

  alias Wicketdesk.Accounts.PasswordReset
  alias Wicketdesk.{Accounts, Companies, Mailer, Repo}

  @new "another long password"

  defp ask(conn, email), do: post(conn, ~p"/forgot-password", %{"user" => %{"email" => email}})

  defp token_from_email(conn, email) do
    conn |> ask(email) |> html_response(200)
    assert_receive {:email, %{to: ^email, subject: "Choose a new" <> _, text: text}}, 1000
    [_, token] = Regex.run(~r"http://localhost:\d+/new-password\?token=(\S+)", text)
    token
  end

  # Until nothing is left in the background.
  defp settle do
    if Task.Supervisor.children(Wicketdesk.Tasks) != [] do
      Process.sleep(10)
      settle()
    end
  end

  defp choose(conn, token, password),
    do: post(conn, ~p"/new-password", %{"token" => token, "user" => %{"password" => password}})

  test "a link sets a new password once and ends every session", %{conn: conn} do
    owner = owner_fixture()
    session = Accounts.create_session(owner)
    token = token_from_email(conn, owner.email)
    second = token_from_email(conn, owner.email)

    page = conn |> get(~p"/new-password?#{[token: token]}") |> html_response(200)
    assert page =~ owner.email
    assert form_targets(page) == [{"POST", ~p"/new-password"}]
    # Only the fingerprint is kept.
    refute Repo.exists?(from r in PasswordReset, where: r.token_hash == ^token)

    # A mistake does not use the link up.
    assert conn |> choose(token, "short") |> html_response(200) =~ "at least 12"
    assert conn |> choose(token, @new) |> redirected_to() == ~p"/sign-in"

    refute Accounts.get_user_by_session_token(session)
    refute Accounts.get_user_by_email_and_password(owner.email, valid_password())
    assert Accounts.get_user_by_email_and_password(owner.email, @new)
    assert_receive {:email, %{subject: "Your Wicketdesk password was changed"}}, 1000

    for used <- [token, second, "nonsense"] do
      assert conn |> choose(used, @new) |> html_response(404)
      assert conn |> get(~p"/new-password?#{[token: used]}") |> html_response(404)
    end
  end

  test "an unknown address and an account that is off get the same page, and no email",
       %{conn: conn} do
    owner = owner_fixture()
    off = staff_fixture(owner.company, :agent)
    {:ok, _} = Companies.turn_off(scope(owner), off.id)

    [known, unknown, turned_off] =
      for email <- [owner.email, unique_email(), off.email], do: ask(conn, email)

    # The hidden form token is different on every page.
    page = &(&1 |> html_response(200) |> String.replace(~r/csrf-token" content="[^"]*/, ""))
    assert page.(known) == page.(unknown)
    assert page.(known) == page.(turned_off)

    settle()
    known_email = owner.email
    assert_receive {:email, %{to: ^known_email}}
    refute_receive {:email, _}, 50
  end

  test "links run out after an hour and when the password or the account changes",
       %{conn: conn} do
    owner = owner_fixture()
    agent = staff_fixture(owner.company, :agent)

    old = token_from_email(conn, agent.email)
    hour_ago = DateTime.add(DateTime.utc_now(:second), -3601)
    Repo.update_all(PasswordReset, set: [inserted_at: hour_ago])
    assert conn |> choose(old, @new) |> html_response(404)

    changed = token_from_email(conn, agent.email)
    {:ok, _} = Accounts.update_password(agent, valid_password(), %{"password" => @new})
    assert conn |> choose(changed, "one more long password") |> html_response(404)

    turned_off = token_from_email(conn, agent.email)
    {:ok, _} = Companies.turn_off(scope(owner), agent.id)
    assert conn |> choose(turned_off, "one more long password") |> html_response(404)
    settle()
  end

  test "a person gets few emails, and the page does not say so", %{conn: conn} do
    set_limit(:reset, {1, 86_400})
    owner = owner_fixture()
    token = token_from_email(conn, owner.email)
    assert conn |> ask(String.upcase(owner.email)) |> html_response(200) =~ "Check your email"
    settle()
    refute_receive {:email, _}, 50
    assert conn |> get(~p"/new-password?#{[token: token]}") |> html_response(200)

    set_limit(:reset_address, {0, 86_400})
    assert conn |> ask(unique_email()) |> html_response(429) =~ "Too many tries"
  end

  test "without an email service the page says so", %{conn: conn} do
    Application.put_env(:wicketdesk, :mailer, :off)
    on_exit(fn -> Application.put_env(:wicketdesk, :mailer, :test) end)

    assert conn |> get(~p"/forgot-password") |> html_response(200) =~ "cannot send email yet"
    assert conn |> ask(owner_fixture().email) |> html_response(200) =~ "cannot send email yet"
  end

  test "odd requests do not crash", %{conn: conn} do
    for params <- [%{}, %{"user" => "x"}, %{"user" => %{"email" => ["a"]}}],
        do: assert(conn |> post(~p"/forgot-password", params) |> html_response(200))

    assert conn |> post(~p"/new-password", %{}) |> html_response(404)
    assert conn |> post(~p"/new-password", %{"token" => ["a"]}) |> html_response(404)
    assert conn |> get(~p"/new-password?token[]=a") |> html_response(404)
  end

  defmodule FakeService do
    import Plug.Conn
    def init(options), do: options

    def call(conn, test: test, status: status) do
      {:ok, body, conn} = read_body(conn)
      send(test, {:request, conn.method, get_req_header(conn, "api-key"), Jason.decode!(body)})
      send_resp(conn, status, ~s({"message":"hidden"}))
    end
  end

  test "the email service gets the right request, and failures stay out of the logs" do
    email = %{to: "ama@x.example", subject: "Héllo", text: "Text"}

    for {status, expected} <- [{201, :ok}, {401, {:error, "the email service answered 401"}}] do
      server =
        start_supervised!(
          {Bandit,
           plug: {FakeService, test: self(), status: status},
           ip: :loopback,
           port: 0,
           startup_log: false},
          id: status
        )

      {:ok, {_, port}} = ThousandIsland.listener_info(server)
      address = ~c"http://127.0.0.1:#{port}/"
      assert Mailer.post(address, "a-key", "desk@x.example", email) == expected

      assert_receive {:request, "POST", ["a-key"], body}

      assert body == %{
               "sender" => %{"name" => "Wicketdesk", "email" => "desk@x.example"},
               "to" => [%{"email" => "ama@x.example"}],
               "subject" => "Héllo",
               "textContent" => "Text"
             }
    end

    assert Mailer.post(~c"http://127.0.0.1:1/", "a-key", "desk@x.example", email) ==
             {:error, "the email service could not be reached"}

    Application.put_env(:wicketdesk, :mailer, :off)
    on_exit(fn -> Application.put_env(:wicketdesk, :mailer, :test) end)

    log =
      capture_log(fn ->
        Mailer.send_later(fn -> email end)
        settle()
      end)

    assert log =~ "An email was not sent"
    refute log =~ "ama@x.example"
  end
end
