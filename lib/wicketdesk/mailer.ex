defmodule Wicketdesk.Mailer do
  @moduledoc """
  Sends short, plain emails.

  The setting `:mailer` says how:

    * `:off` sends nothing. Pages that need email say so.
    * `{:brevo, key, from}` sends through Brevo's web address. Render's free
      servers cannot use the older way of sending, SMTP.
    * `{:folder, path}` writes a text file for each email, for development.
    * `:test` gives the email to the test that caused it.
  """
  require Logger

  @brevo ~c"https://api.brevo.com/v3/smtp/email"
  @timeout 10_000

  def on?, do: setting() != :off

  @doc """
  Sends in the background, so a page never waits for the email service.

  A failure is written in the log without the address or the text.
  """
  def send_later(fun) when is_function(fun, 0) do
    {:ok, _pid} =
      Task.Supervisor.start_child(Wicketdesk.Tasks, fn ->
        with %{} = email <- fun.(),
             {:error, reason} <- deliver(setting(), email) do
          Logger.error("An email was not sent: #{reason}")
        end
      end)

    :ok
  end

  defp setting, do: Application.fetch_env!(:wicketdesk, :mailer)

  defp deliver(:off, _email), do: {:error, "email is turned off"}

  defp deliver(:test, email) do
    [test | _] = Process.get(:"$callers")
    send(test, {:email, email})
    :ok
  end

  defp deliver({:folder, path}, email) do
    File.mkdir_p!(path)
    name = "#{System.os_time(:millisecond)}-#{System.unique_integer([:positive])}.txt"
    text = "To: #{email.to}\nSubject: #{email.subject}\n\n#{email.text}"
    File.write!(Path.join(path, name), text)
  end

  defp deliver({:brevo, key, from}, email), do: post(@brevo, key, from, email)

  @doc false
  def post(address, key, from, email) do
    body =
      Jason.encode!(%{
        sender: %{name: "Wicketdesk", email: from},
        to: [%{email: email.to}],
        subject: email.subject,
        textContent: email.text
      })

    headers = [{~c"api-key", to_charlist(key)}, {~c"accept", ~c"application/json"}]
    request = {address, headers, ~c"application/json", body}

    options = [
      timeout: @timeout,
      connect_timeout: @timeout,
      autoredirect: false,
      # Erlang does not check the other side's certificate unless it is told to.
      ssl: [
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        depth: 4,
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ]
      ]
    ]

    # Only the status goes in the log. The answer may repeat the address.
    case :httpc.request(:post, request, options, []) do
      {:ok, {{_, status, _}, _, _}} when status in 200..299 -> :ok
      {:ok, {{_, status, _}, _, _}} -> {:error, "the email service answered #{status}"}
      {:error, _} -> {:error, "the email service could not be reached"}
    end
  end
end
