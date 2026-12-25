defmodule WicketdeskWeb.ChatController do
  @moduledoc """
  Where a customer writes to a company: on its own page, or in the chat box
  that approved websites show.
  """
  use WicketdeskWeb, :controller

  alias Wicketdesk.{Chats, Demo}

  def show(conn, params), do: show_chat(conn, params, false)

  # Browsers refuse to show this page on any website that is not listed.
  def embed(conn, params), do: show_chat(conn, params, true)

  defp show_chat(conn, %{"key" => key}, framed?) do
    if company = Chats.get_company_by_chat_key(key) do
      conn
      |> put_root_layout(html: {WicketdeskWeb.Layouts, :chat})
      |> allow_websites(framed?, company)
      |> render(:show,
        company: company,
        framed?: framed?,
        demo?: Demo.demo?(company),
        page_title: "Chat with #{company.name}"
      )
    else
      conn
      |> put_status(:not_found)
      |> put_root_layout(false)
      |> put_view(html: WicketdeskWeb.ErrorHTML)
      |> render(:"404")
    end
  end

  defp allow_websites(conn, false, _company), do: conn

  # `Companies.Website` only lets plain addresses into this list.
  defp allow_websites(conn, true, company) do
    [policy] = get_resp_header(conn, "content-security-policy")
    allowed = Enum.join(["frame-ancestors 'self'" | company.websites], " ")

    put_resp_header(
      conn,
      "content-security-policy",
      String.replace(policy, "frame-ancestors 'none'", allowed)
    )
  end
end
