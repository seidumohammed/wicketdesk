defmodule WicketdeskWeb.TeamNowLive do
  @moduledoc """
  The queue and the team at this moment, for owners and managers.

  Any news makes it read everything again, at most once a second. When
  nothing happens it asks the database for nothing.
  """
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.ReportParts

  alias Wicketdesk.Chats.Chat
  alias Wicketdesk.{Chats, Companies, LocalTime, Presence, Reports}

  @pause 1_000

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if connected?(socket) do
      Chats.subscribe_inbox(scope)
      Companies.subscribe(scope)
      Presence.subscribe(scope.company.id)
    end

    {:ok, socket |> assign(page_title: "Right now", now: DateTime.utc_now()) |> load()}
  end

  @impl true
  def handle_info(:read_again, socket), do: {:noreply, load(socket)}

  def handle_info(_news, %{assigns: %{waiting?: true}} = socket), do: {:noreply, socket}

  def handle_info(_news, socket) do
    Process.send_after(self(), :read_again, @pause)
    {:noreply, assign(socket, waiting?: true)}
  end

  defp load(socket) do
    # The limit, zone or hours may have changed since the page was opened.
    scope = socket.assigns.current_scope
    scope = %{scope | company: Companies.get_company(scope)}
    today = scope.company.time_zone |> LocalTime.today() |> Reports.last_days(1)
    state = Reports.now(scope)
    online = Presence.online_ids(scope.company.id)

    assign(socket,
      current_scope: scope,
      waiting?: false,
      queue: state.queue,
      queued: state.queued,
      people: Enum.sort_by(state.people, &(&1.id not in online)),
      online: online,
      today: Reports.totals(scope, today)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:reports}>
      <.header>
        Right now
        <:subtitle>This page updates by itself.</:subtitle>
      </.header>
      <.report_tabs active={:now} />

      <div id="team-now" phx-hook="WaitingTimes" data-now={DateTime.to_iso8601(@now)}>
        <dl class="figures">
          <.figure id="now-queued" label="In the queue" value={to_string(@queued)} />
          <.figure
            id="now-online"
            label="People online"
            value={"#{Enum.count(@people, &(&1.id in @online))} of #{length(@people)}"}
          />
          <.figure id="now-held" label="Chats with people" value={sum(@people, :held)} />
          <.figure
            id="now-waiting"
            label="Of those, waiting for a reply"
            value={sum(@people, :waiting)}
          />
          <.figure
            id="now-today"
            label="Customers today"
            value={to_string(@today.visits)}
            note={"#{@today.unanswered} not answered yet"}
          />
          <.figure
            id="now-reply"
            label="Usual first reply today"
            value={duration(@today.first_reply)}
          />
        </dl>

        <div class="grid items-start gap-6 lg:grid-cols-2">
          <section class="panel" aria-labelledby="now-queue-title">
            <h2 id="now-queue-title">Queue</h2>
            <p :if={@queue == []} class="quiet">Nobody is waiting for someone to answer.</p>
            <ol :if={@queue != []} id="now-queue" class="rows now-rows">
              <li :for={chat <- @queue} id={"now-chat-#{chat.id}"}>
                <.link navigate={~p"/inbox/#{chat}"}>{Chat.label(chat)}</.link>
                <span class="waited" data-since={DateTime.to_iso8601(chat.queued_at)}></span>
              </li>
            </ol>
            <p :if={@queued > length(@queue)} class="quiet mt-3">
              And {@queued - length(@queue)} more.
            </p>
          </section>

          <section class="panel" aria-labelledby="now-people-title">
            <h2 id="now-people-title">People</h2>
            <ul id="now-people" class="rows now-rows">
              <li :for={person <- @people} id={"now-person-#{person.id}"}>
                <div>
                  <p class="font-bold">{person.name}</p>
                  <p class="quiet">
                    <%= if person.id not in @online and person.away_deadline do %>
                      Offline, chats move on in
                      <span data-until={DateTime.to_iso8601(person.away_deadline)}></span>
                    <% else %>
                      {status(person, @online)}
                    <% end %>
                  </p>
                </div>
                <div class="text-right">
                  <p>{person.held}/{@current_scope.company.chat_limit} chats</p>
                  <p :if={person.oldest}>
                    Reply due
                    <span class="waited" data-since={DateTime.to_iso8601(person.oldest)}></span>
                  </p>
                </div>
              </li>
            </ul>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp sum(people, key), do: people |> Enum.sum_by(& &1[key]) |> to_string()

  defp status(person, online) do
    cond do
      person.id not in online -> "Offline"
      person.accepting? -> "Online"
      true -> "Online, not taking new chats"
    end
  end
end
