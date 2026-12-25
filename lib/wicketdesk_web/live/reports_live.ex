defmodule WicketdeskWeb.ReportsLive do
  @moduledoc "Figures for a period. The address holds the dates, so it can be shared."
  use WicketdeskWeb, :live_view

  import WicketdeskWeb.ReportParts

  alias Wicketdesk.{Companies, LocalTime, Reports}

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    scope = %{scope | company: Companies.get_company(scope)}
    {:ok, assign(socket, page_title: "Figures", current_scope: scope)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.current_scope
    period = Reports.period(scope, params)
    {step, points} = Reports.over_time(scope, period)

    {:noreply,
     assign(socket,
       period: period,
       today: LocalTime.today(scope.company.time_zone),
       totals: Reports.totals(scope, period),
       step: step,
       points: points,
       people: Reports.people(scope, period),
       comments: Reports.comments(scope, period)
     )}
  end

  @impl true
  def handle_event("show", %{"from" => from, "to" => to}, socket) do
    {:noreply, push_patch(socket, to: ~p"/reports?#{[from: from, to: to]}")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:reports}>
      <.header>
        Figures
        <:subtitle>{date(@period.from)} to {date(@period.to)}</:subtitle>
      </.header>
      <.report_tabs active={:figures} />

      <form id="period-form" class="period" phx-submit="show">
        <div class="period-choices">
          <.link
            :for={{days, label} <- [{1, "Today"}, {7, "7 days"}, {30, "30 days"}, {90, "90 days"}]}
            patch={~p"/reports?#{@today |> Reports.last_days(days) |> Reports.to_params()}"}
            class="button"
            aria-current={@period == Reports.last_days(@today, days) && "true"}
          >
            {label}
          </.link>
        </div>
        <div>
          <label for="from">From</label>
          <input type="date" id="from" name="from" value={@period.from} max={@today} class="field" />
        </div>
        <div>
          <label for="to">To</label>
          <input type="date" id="to" name="to" value={@period.to} max={@today} class="field" />
        </div>
        <.button>Show</.button>
        <a
          id="download"
          href={~p"/reports/chats.csv?#{Reports.to_params(@period)}"}
          class="button"
          download
        >
          Download CSV
        </a>
      </form>

      <dl class="figures">
        <.figure
          id="visits"
          label="Customers who wrote"
          value={to_string(@totals.visits)}
          note={@totals.while_closed > 0 && "#{@totals.while_closed} while you were closed"}
        />
        <.figure
          id="answered"
          label="Got a reply"
          value={to_string(@totals.answered)}
          note={@totals.unanswered > 0 && "#{@totals.unanswered} still waiting"}
        />
        <.figure
          id="first-reply"
          label="Usual first reply"
          value={duration(@totals.first_reply)}
          note={@totals.slow_reply && "9 in 10 within #{duration(@totals.slow_reply)}"}
        />
        <.figure id="given" label="Usual wait in the queue" value={duration(@totals.given)} />
        <.figure id="rated" label="Rated good" value={rated(@totals)} />
      </dl>

      <div class="grid items-start gap-6 lg:grid-cols-2">
        <.bars
          id="visits-chart"
          title={"Customers who wrote, by #{@step}"}
          column="Customers"
          points={points(@points, @step, :visits, &to_string/1)}
          marks={@points |> most(:visits) |> count_marks()}
        />
        <.bars
          id="reply-chart"
          title={"Usual first reply, by #{@step}"}
          column="Usual first reply"
          points={points(@points, @step, :first_reply, &duration/1)}
          marks={@points |> most(:first_reply) |> time_marks()}
        />
      </div>

      <section class="panel mt-6" aria-labelledby="people-title">
        <h2 id="people-title">People</h2>
        <div class="table-scroll" tabindex="0" role="region" aria-label="Figures for each person">
          <table id="people">
            <thead>
              <tr>
                <th scope="col">Name</th>
                <th scope="col">Messages sent</th>
                <th scope="col">First replies</th>
                <th scope="col">Usual first reply</th>
                <th scope="col">Chats closed</th>
                <th scope="col">Rated good</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={person <- @people} id={"figures-#{person.id}"}>
                <th scope="row">
                  {person.name}<span :if={person.off} class="tag tag-off">Account off</span>
                </th>
                <td>{person.replies}</td>
                <td>{person.first_replies}</td>
                <td>{duration(person.first_reply)}</td>
                <td>{person.closed}</td>
                <td>{rated(person)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="panel mt-6" aria-labelledby="comments-title">
        <h2 id="comments-title">What customers said</h2>
        <p :if={@comments == []} class="quiet">No customer left a comment in this period.</p>
        <ul :if={@comments != []} id="comments" class="rows">
          <li :for={comment <- @comments}>
            <div class="min-w-0">
              <p class="break-words whitespace-pre-line">{comment.comment}</p>
              <p class="quiet">
                {if comment.good, do: "Good", else: "Not good"}, about a chat closed by {comment.person}
              </p>
            </div>
            <.link navigate={~p"/inbox/#{comment.chat_id}"}>
              {comment.customer_name || "Customer #{comment.chat_id}"}
            </.link>
          </li>
        </ul>
      </section>

      <details id="how-counted" class="mt-6">
        <summary>How these are counted</summary>
        <ul class="mt-2 list-disc pl-5">
          <li>
            A customer is counted each time they start a chat or open a closed one again. Everything
            that follows belongs to that day.
          </li>
          <li>"Usual" is the middle value: half were quicker and half were slower.</li>
          <li>
            Times leave out customers who wrote while you were closed. A chat that starts just
            before you close still counts in full.
          </li>
          <li>A rating belongs to the person who closed the chat.</li>
        </ul>
      </details>
    </Layouts.app>
    """
  end

  defp most(points, key), do: points |> Enum.map(&(&1[key] || 0)) |> Enum.max()

  defp points(points, step, key, text) do
    for point <- points do
      day = Calendar.strftime(point.date, "%-d %b")

      %{
        short: day,
        label:
          if(step == :week,
            do: "week of #{day}",
            else: Calendar.strftime(point.date, "%a #{day}")
          ),
        value: point[key],
        text: text.(point[key])
      }
    end
  end

  defp date(date), do: Calendar.strftime(date, "%-d %B %Y")
end
