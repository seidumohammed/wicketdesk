defmodule WicketdeskWeb.CompanyDataController do
  @moduledoc """
  Where an owner downloads or deletes everything the company has.

  Both ask for the password again. An open page on a shared computer must
  not be enough to take or destroy a company's data.
  """
  use WicketdeskWeb, :controller

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.{Activity, Companies, CompanyData, Limits}
  alias WicketdeskWeb.Auth

  def show(conn, _params), do: page(conn)

  def download(conn, params) do
    %{user: user, company: company} = scope = conn.assigns.current_scope

    with :ok <- Limits.hit(:password, user.id),
         true <-
           User.valid_password?(user, field(params, "password")) || {:error, :wrong_password},
         :ok <- Limits.hit(:download, user.id) do
      Limits.clear(:password, user.id)
      Activity.record!(user, :downloaded_data)
      today = DateTime.utc_now() |> DateTime.shift_zone!(company.time_zone) |> DateTime.to_date()

      conn
      |> put_resp_content_type("application/json")
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header(
        "content-disposition",
        ~s(attachment; filename="wicketdesk-#{today}.json")
      )
      |> send_chunked(200)
      |> send_pieces(CompanyData.export(scope))
    else
      {:error, reason} -> refuse(conn, :download_error, reason)
    end
  end

  # Stops reading the database if the browser goes away.
  defp send_pieces(conn, pieces) do
    Enum.reduce_while(pieces, conn, fn piece, conn ->
      case chunk(conn, piece) do
        {:ok, conn} -> {:cont, conn}
        {:error, _closed} -> {:halt, conn}
      end
    end)
  end

  def delete(conn, params) do
    scope = conn.assigns.current_scope

    with :ok <- Limits.hit(:password, scope.user.id),
         {:ok, company} <-
           Companies.delete_company(scope, field(params, "password"), field(params, "name")) do
      conn
      |> put_flash(:info, "#{company.name} and all its data are deleted.")
      |> Auth.sign_out()
    else
      {:error, reason} -> refuse(conn, :delete_error, reason)
    end
  end

  defp field(params, name), do: if(is_binary(params[name]), do: params[name], else: "")

  defp refuse(conn, form, reason), do: conn |> put_status(422) |> page([{form, explain(reason)}])

  defp explain({:too_many, seconds}),
    do: "Too many tries. Wait #{Limits.in_words(seconds)}, then try again."

  defp explain(:wrong_password), do: "The password is not right."
  defp explain(:wrong_name), do: "That is not the company's name."
  defp explain(:not_allowed), do: "Only owners can do this."

  defp page(conn, errors \\ []) do
    conn
    |> assign(:page_title, "Company data")
    |> render(:show, download_error: errors[:download_error], delete_error: errors[:delete_error])
  end
end
