defmodule WicketdeskWeb.ActivityLive do
  @moduledoc "The log of what staff did."
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.Clock
  import WicketdeskWeb.ReportParts

  alias Wicketdesk.Accounts.User
  alias Wicketdesk.Activity
  alias Wicketdesk.Chats.{Chat, Event}
  alias Wicketdesk.Companies

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Activity",
       staff: Companies.list_staff(socket.assigns.current_scope)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    person = Enum.find(socket.assigns.staff, &(to_string(&1.id) == params["person"]))
    before = Activity.parse_cursor(params["before"])

    {entries, more?} =
      Activity.list(socket.assigns.current_scope, user_id: person && person.id, before: before)

    {:noreply,
     assign(socket, person: person, entries: entries, more?: more?, newest?: is_nil(before))}
  end

  @impl true
  def handle_event("choose", %{"person" => id}, socket) do
    {:noreply, push_patch(socket, to: log_path(id, nil))}
  end

  defp log_path(person, before) do
    params =
      Enum.reject([person: person, before: before], fn {_, value} -> value in [nil, ""] end)

    ~p"/reports/activity?#{params}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:reports}>
      <.header>
        Activity
        <:subtitle>What your team did, newest first. Nobody can change this list.</:subtitle>
      </.header>
      <.report_tabs active={:activity} />

      <form id="person-form" class="mb-5 max-w-xs" phx-change="choose">
        <label for="person">Show</label>
        <select id="person" name="person" class="field">
          {Phoenix.HTML.Form.options_for_select(
            [{"Everyone", ""} | Enum.map(@staff, &{&1.name, &1.id})],
            @person && @person.id
          )}
        </select>
      </form>

      <p :if={@entries == []} class="quiet">There is nothing here yet.</p>
      <ol :if={@entries != []} id="activity" class="panel activity">
        <li :for={entry <- @entries} id={"entry-#{Activity.cursor(entry)}"}>
          <span class="quiet">{clock(entry.inserted_at, @current_scope.company)}</span>
          <span><.entry entry={entry} /></span>
        </li>
      </ol>
      <p class="mt-4 flex gap-4">
        <.link :if={not @newest?} patch={log_path(@person && @person.id, nil)}>Newest</.link>
        <.link
          :if={@more?}
          id="older"
          patch={log_path(@person && @person.id, @entries |> List.last() |> Activity.cursor())}
        >
          Older
        </.link>
      </p>
    </Layouts.app>
    """
  end

  attr :entry, :map, required: true

  defp entry(%{entry: %Event{}} = assigns) do
    ~H"""
    {who_moved(@entry)}
    <.link navigate={~p"/inbox/#{@entry.chat}"}>{Chat.label(@entry.chat)}</.link>
    {where_to(@entry)}
    """
  end

  defp entry(assigns), do: ~H"{action(@entry)}"

  defp who_moved(%{kind: :assigned} = event), do: "#{name(event.agent)} was given"
  defp who_moved(%{kind: :taken} = event), do: "#{name(event.agent)} took"
  defp who_moved(%{kind: :passed} = event), do: "#{name(event.by)} passed"
  defp who_moved(%{kind: :closed} = event), do: "#{name(event.by)} closed the chat with"
  defp who_moved(%{kind: :released}), do: "An account was turned off, so"
  defp who_moved(%{kind: :handed_over}), do: "A connection was lost, so"

  defp where_to(%{kind: :passed} = event), do: "to #{name(event.agent)}"

  defp where_to(%{kind: kind}) when kind in [:released, :handed_over],
    do: "went back to the queue"

  defp where_to(_event), do: ""

  defp action(%{kind: kind, detail: detail} = action) do
    who = name(action.user)
    whom = name(action.target)

    case kind do
      :invited -> "#{who} invited #{detail}"
      :cancelled_invitation -> "#{who} cancelled the invitation for #{detail}"
      :joined -> "#{who} joined the team"
      :changed_role -> "#{who} changed the role of #{whom} to #{detail}"
      :turned_off -> "#{who} turned off the account of #{whom}"
      :turned_on -> "#{who} turned on the account of #{whom}"
      :changed_company -> "#{who} changed the company details"
      :changed_hours -> "#{who} changed the opening hours"
      :saved_reply -> "#{who} saved the reply \"#{detail}\""
      :deleted_reply -> "#{who} deleted the reply \"#{detail}\""
      :added_website -> "#{who} approved the website #{detail}"
      :removed_website -> "#{who} removed the website #{detail}"
      :started_chats -> "#{who} started taking new chats"
      :stopped_chats -> "#{who} stopped taking new chats"
      :downloaded_report -> "#{who} downloaded chats, #{detail}"
      :downloaded_data -> "#{who} downloaded all company data"
      :deleted_chat -> "#{who} deleted #{detail} for good"
    end
  end

  defp name(nil), do: nil
  defp name(%User{name: name}), do: name
end
