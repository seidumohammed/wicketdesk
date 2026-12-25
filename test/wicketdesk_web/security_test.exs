defmodule WicketdeskWeb.SecurityTest do
  @moduledoc """
  Rules that hold for every page. The pages come from the router, so one that
  is added later is checked too.
  """
  use WicketdeskWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  # Anyone may open these.
  @public ~w(/ /health /register /sign-in /sign-out /forgot-password /new-password /privacy
             /join /chat/:key /embed/:key)

  # What each role may open, apart from the public pages.
  @everyone ~w(/account /inbox /inbox/:id /search /team)
  @managers ~w(/company /company/replies /reports /reports/now /reports/activity
               /reports/chats.csv)
  @owners ~w(/company/data /company/data/download /company/data/delete)

  defp routes do
    for %{path: path, verb: verb} <- WicketdeskWeb.Router.__routes__(),
        not String.starts_with?(path, "/dev"),
        do: {if(verb == :*, do: :get, else: verb), path}
  end

  defp open(conn, {verb, path}) do
    path = path |> String.replace(":id", "1") |> String.replace(":key", Ecto.UUID.generate())
    dispatch(conn, @endpoint, verb, path)
  end

  test "every page is on one of the lists above" do
    listed = @public ++ @everyone ++ @managers ++ @owners
    assert routes() |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort() == Enum.sort(listed)
  end

  test "a stranger is sent to sign in", %{conn: conn} do
    for {_, path} = route <- routes(), path not in @public do
      assert conn |> open(route) |> redirected_to() == ~p"/sign-in", inspect(route)
    end
  end

  test "each role is stopped where it should be", %{conn: conn} do
    owner = owner_fixture()

    for {role, closed} <- [agent: @managers ++ @owners, manager: @owners] do
      conn = sign_in(conn, staff_fixture(owner.company, role))

      for {_, path} = route <- routes(), path in closed do
        assert conn |> open(route) |> redirected_to() == ~p"/inbox", inspect({role, route})
      end
    end
  end

  test "every page tells the browser to be strict", %{conn: conn} do
    owner = owner_fixture()

    for signed_in <- [conn, sign_in(conn, owner)], {:get, path} = route <- routes() do
      if path != "/health" do
        done = open(signed_in, route)
        [policy] = get_resp_header(done, "content-security-policy")
        assert policy =~ "default-src 'self'", path
        assert policy =~ "frame-ancestors 'none'" or path == "/embed/:key", path
        refute policy =~ "unsafe-eval"
        assert ["nosniff"] = get_resp_header(done, "x-content-type-options")
        assert ["strict-origin-when-cross-origin"] = get_resp_header(done, "referrer-policy")
      end
    end
  end

  test "every form goes to an address that exists", %{conn: conn} do
    owner = owner_fixture()

    found =
      for signed_in <- [conn, sign_in(conn, owner)],
          {:get, path} = route <- routes(),
          path != "/reports/chats.csv",
          target <- signed_in |> open(route) |> Map.fetch!(:resp_body) |> form_targets() do
        {method, action} = target
        route = Phoenix.Router.route_info(WicketdeskWeb.Router, method, action, "localhost")
        assert is_map(route), "#{path} has a form for #{method} #{action}"
        target
      end

    assert {"POST", "/company/data/delete"} in found
  end

  # PostgreSQL refuses this character, which must not become a server error.
  test "a zero byte in a form is an ordinary mistake", %{conn: conn} do
    bad = "a\0b@x.example"
    person = %{"email" => bad, "name" => "a\0b", "password" => valid_password()}
    assert conn |> post(~p"/sign-in", %{"user" => person}) |> html_response(200)
    assert conn |> post(~p"/forgot-password", %{"user" => person}) |> html_response(200)

    assert conn
           |> post(~p"/register", %{"company" => %{"name" => "a\0b"}, "owner" => person})
           |> redirected_to() == ~p"/inbox"

    signed_in = sign_in(conn, owner_fixture())
    assert {:ok, _, _} = live(signed_in, "/search?q=a%00b&tag=a%00b")
    {:ok, view, _} = live(signed_in, ~p"/company")
    render_submit(view, "save", %{"company" => %{"name" => "a\0b"}})
    render_submit(view, "save_hours", %{"hours" => %{"closed_message" => "a\0b"}})
    render_submit(view, "add_website", %{"website" => %{"address" => "a\0b.example"}})
    {:ok, view, _} = live(signed_in, ~p"/company/replies")
    render_submit(view, "save", %{"saved_reply" => %{"name" => "a\0b", "body" => "a\0b"}})
    {:ok, view, _} = live(signed_in, ~p"/team")
    render_submit(view, "invite", %{"invitation" => %{"email" => bad, "role" => "agent"}})
  end
end
