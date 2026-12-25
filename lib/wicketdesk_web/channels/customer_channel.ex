defmodule WicketdeskWeb.CustomerChannel do
  @moduledoc """
  One customer's side of their own chat.

  The browser never names a chat. The server finds it from the token, so
  there is no chat number to guess.

  Anyone can connect, so everything here is limited. A browser that is too
  fast is told how long to wait, and it keeps the message until then.
  """
  use WicketdeskWeb, :channel

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Assignments.Router
  alias Wicketdesk.{Chats, Companies, Limits, OpeningHours}

  @max_seq 2_147_483_647

  @impl true
  def join("chat", %{"key" => key, "token" => token, "after" => seq}, socket)
      when seq in 0..@max_seq do
    with :ok <- Limits.hit(:chat_open, socket.assigns.address),
         {:ok, customer} <- Chats.identify_customer(key, token) do
      # Subscribe first, then read. The other way round could miss a message.
      Chats.subscribe(customer)
      holder = Chats.customer_holder(customer)
      # After a restart this may be the first person back, with nobody to answer.
      if holder && holder.status != :closed, do: Router.notify(customer.company_id)
      Companies.subscribe_hours(customer.company_id)

      socket =
        socket
        |> assign(customer: customer, started?: false, hours_timer: nil)
        |> watch_hours(Chats.get_company_by_chat_key(key))

      page =
        Map.merge(page_after(customer, seq), %{
          holder: holder(holder),
          opening: opening(socket.assigns.company)
        })

      {:ok, page, socket}
    else
      :error -> {:error, %{reason: "not_found"}}
      {:error, {:too_many, seconds}} -> {:error, too_many(seconds)}
    end
  end

  def join(_topic, _params, _socket), do: {:error, %{reason: "bad_request"}}

  @impl true
  def handle_in(event, params, socket) do
    case Limits.hit(:chat_event, who(socket)) do
      :ok -> handle(event, params, socket)
      {:error, {:too_many, seconds}} -> {:reply, {:error, too_many(seconds)}, socket}
    end
  end

  defp handle("send", %{"id" => id, "body" => body} = params, socket) do
    attrs = %{
      client_id: id,
      body: body,
      customer_name: params["name"],
      customer_contact: params["contact"]
    }

    with :ok <- Limits.hit(:chat_message, who(socket)),
         :ok <- Limits.hit(:chat_message_address, socket.assigns.address),
         {:ok, socket} <- check_new_chat(socket),
         {:ok, message} <- Chats.send_from_customer(socket.assigns.customer, attrs) do
      {:reply, {:ok, %{message: to_json(message)}}, socket}
    else
      {:error, {:too_many, seconds}} -> {:reply, {:error, too_many(seconds)}, socket}
      {:error, _} -> {:reply, {:error, %{reason: "not_accepted"}}, socket}
    end
  end

  defp handle("catch_up", %{"after" => seq}, socket) when seq in 0..@max_seq do
    {:reply, {:ok, page_after(socket.assigns.customer, seq)}, socket}
  end

  defp handle("rate", %{"version" => version, "good" => good} = params, socket)
       when is_integer(version) and is_boolean(good) do
    attrs = %{good: good, comment: params["comment"]}

    case Chats.rate(socket.assigns.customer, version, attrs) do
      {:ok, _chat} -> {:reply, :ok, socket}
      {:error, _} -> {:reply, {:error, %{reason: "not_accepted"}}, socket}
    end
  end

  defp handle("typing", _params, socket) do
    Chats.typing(socket.assigns.customer, :customer)
    {:noreply, socket}
  end

  defp handle(_event, _params, socket) do
    {:reply, {:error, %{reason: "bad_request"}}, socket}
  end

  defp who(%{assigns: %{customer: customer}}), do: {customer.company_id, customer.token_hash}

  # A new token costs nothing to make, so new chats are counted by address.
  defp check_new_chat(%{assigns: %{started?: true}} = socket), do: {:ok, socket}

  defp check_new_chat(socket) do
    with false <- Chats.started?(socket.assigns.customer),
         {:error, _} = error <- Limits.hit(:new_chat, socket.assigns.address) do
      error
    else
      _ -> {:ok, assign(socket, started?: true)}
    end
  end

  defp too_many(seconds), do: %{reason: "too_many", seconds: seconds}

  @impl true
  def handle_info({:message, message}, socket) do
    push(socket, "message", to_json(message))
    {:noreply, socket}
  end

  def handle_info({:holder, holder}, socket) do
    push(socket, "holder", holder(holder))
    {:noreply, socket}
  end

  def handle_info({:hours, company}, socket) do
    push(socket, "opening", opening(company))
    {:noreply, watch_hours(socket, company)}
  end

  def handle_info(:hours_passed, socket) do
    push(socket, "opening", opening(socket.assigns.company))
    {:noreply, watch_hours(socket, socket.assigns.company)}
  end

  # Someone at the company deleted the chat. The next message starts a new one.
  def handle_info(:deleted, socket) do
    push(socket, "deleted", %{})
    {:noreply, assign(socket, started?: false)}
  end

  def handle_info(:company_deleted, socket) do
    push(socket, "gone", %{})
    {:noreply, socket}
  end

  def handle_info({:typing, {:staff, user}}, socket) do
    push(socket, "typing", %{name: User.first_name(user)})
    {:noreply, socket}
  end

  def handle_info({:typing, :customer}, socket), do: {:noreply, socket}

  defp page_after(customer, seq) do
    messages = Chats.customer_messages(customer, seq)
    %{messages: Enum.map(messages, &to_json/1), more: length(messages) == Chats.page_size()}
  end

  # The company is kept here, so the clock alone never asks the database.
  defp watch_hours(socket, company) do
    if socket.assigns.hours_timer, do: Process.cancel_timer(socket.assigns.hours_timer)

    timer =
      if change = OpeningHours.next_change(company) do
        wait = max(DateTime.diff(change, DateTime.utc_now(), :millisecond), 0) + 50
        Process.send_after(self(), :hours_passed, wait)
      end

    assign(socket, company: company, hours_timer: timer)
  end

  defp opening(company) do
    opens_at = OpeningHours.next_opening(company)
    %{open: is_nil(opens_at), opens_at: opens_at, message: opens_at && company.closed_message}
  end

  defp holder(nil), do: nil

  defp holder(%{version: version, status: status, agent: agent} = holder) do
    %{
      # Tells the browser whether this is still the chat it knows.
      started: holder.inserted_at,
      version: version,
      status: status,
      name: agent && User.first_name(agent),
      contact: holder.contact?,
      rating: holder.rating && Map.take(holder.rating, [:good, :comment])
    }
  end

  # Only what a customer may see: a first name, never an email or a staff ID.
  defp to_json(message) do
    base = %{
      seq: message.seq,
      sender: message.sender,
      body: message.body,
      sent_at: message.inserted_at
    }

    case message.sender do
      :customer -> Map.put(base, :id, message.client_id)
      :staff -> Map.put(base, :name, User.first_name(message.user))
    end
  end
end
