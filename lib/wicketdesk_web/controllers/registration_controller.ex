defmodule WicketdeskWeb.RegistrationController do
  use WicketdeskWeb, :controller

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Companies
  alias Wicketdesk.Companies.Company
  alias Wicketdesk.Limits
  alias WicketdeskWeb.{Auth, ClientAddress}

  plug :check_open
  plug :check_limit when action == :create

  def new(conn, _params), do: show(conn, Company.changeset(%Company{}, %{}), blank_owner())

  def create(conn, params) do
    params = %{"company" => section(params, "company"), "owner" => section(params, "owner")}

    case Companies.register_company(params) do
      {:ok, owner} ->
        conn
        |> put_flash(:info, "#{owner.company.name} is ready. Invite your team below.")
        |> Auth.sign_in(owner)

      # Check both halves again, so all mistakes appear at once. The half that
      # failed keeps its own answer, which may come from the database.
      {:error, %{data: %Company{}} = company} ->
        show(conn, company, check_owner(params))

      {:error, %{data: %User{}} = owner} ->
        show(conn, Company.changeset(%Company{}, params["company"]), owner)
    end
  end

  # The public demo server takes no sign-ups, so it collects no real details.
  defp check_open(conn, _opts) do
    if Application.fetch_env!(:wicketdesk, :registration_open) do
      conn
    else
      conn
      |> put_flash(:info, "New companies cannot join here. Try the demo instead.")
      |> redirect(to: ~p"/")
      |> halt()
    end
  end

  defp check_limit(conn, _opts) do
    case Limits.hit(:register, ClientAddress.get(conn)) do
      :ok ->
        conn

      {:error, {:too_many, seconds}} ->
        conn
        |> put_flash(:error, "Too many tries. Wait #{Limits.in_words(seconds)}, then try again.")
        |> redirect(to: ~p"/register")
        |> halt()
    end
  end

  defp show(conn, company, owner) do
    conn
    |> assign(:page_title, "Create a company")
    |> render(:new,
      company: Phoenix.Component.to_form(company, as: "company"),
      owner: Phoenix.Component.to_form(owner, as: "owner")
    )
  end

  defp blank_owner, do: User.registration_changeset(%User{}, %{}, hash_password: false)

  defp check_owner(params) do
    %{
      User.registration_changeset(%User{}, params["owner"], hash_password: false)
      | action: :insert
    }
  end

  defp section(params, key) do
    case params[key] do
      %{} = fields -> fields
      _ -> %{}
    end
  end
end
