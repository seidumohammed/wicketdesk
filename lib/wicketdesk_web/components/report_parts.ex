defmodule WicketdeskWeb.ReportParts do
  @moduledoc "The pieces that the pages for managers share."
  use WicketdeskWeb, :html

  attr :active, :atom, required: true

  def report_tabs(assigns) do
    ~H"""
    <nav class="tabs" aria-label="Reports">
      <.link navigate={~p"/reports/now"} aria-current={@active == :now && "page"}>Right now</.link>
      <.link navigate={~p"/reports"} aria-current={@active == :figures && "page"}>Figures</.link>
      <.link navigate={~p"/reports/activity"} aria-current={@active == :activity && "page"}>
        Activity
      </.link>
    </nav>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :note, :string, default: nil

  def figure(assigns) do
    ~H"""
    <div id={@id} class="figure">
      <dt>{@label}</dt>
      <dd>
        <strong>{@value}</strong>
        <span :if={@note} class="quiet">{@note}</span>
      </dd>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :points, :list, required: true, doc: "maps with `label`, `short`, `value` and `text`"
  attr :marks, :list, required: true, doc: "values for the lines behind, with their text"
  attr :column, :string, required: true

  # Plain elements, so it needs no script. The same numbers are in the table.
  def bars(assigns) do
    {top, _text} = List.last(assigns.marks)
    # A phone has room for five labels under the bars.
    every = max(ceil(length(assigns.points) / 5), 1)
    assigns = assign(assigns, top: top, every: every)

    ~H"""
    <section id={@id} class="panel" aria-labelledby={"#{@id}-title"}>
      <h2 id={"#{@id}-title"}>{@title}</h2>
      <div class="bars" aria-hidden="true">
        <div :for={{value, text} <- @marks} class="bars-line" style={"bottom: #{share(value, @top)}%"}>
          <span>{text}</span>
        </div>
        <div class="bars-columns">
          <div :for={{point, n} <- Enum.with_index(@points)} class="bars-column">
            <div
              :if={(point.value || 0) > 0}
              class="bar"
              style={"height: #{share(point.value, @top)}%"}
            >
            </div>
            <p class={["bars-tip", n * 2 >= length(@points) && "bars-tip-left"]}>
              <strong>{point.text}</strong> {point.label}
            </p>
            <span :if={rem(n, @every) == 0} class="bars-day">{point.short}</span>
          </div>
        </div>
      </div>
      <details class="mt-3">
        <summary>Show as a table</summary>
        <div class="table-scroll">
          <table>
            <thead>
              <tr>
                <th scope="col">Date</th>
                <th scope="col">{@column}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={point <- @points}>
                <th scope="row">{point.label}</th>
                <td>{point.text}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </details>
    </section>
    """
  end

  defp share(value, top), do: Float.round(value * 100 / top, 2)

  @doc "Lines behind a chart of whole numbers, as `{value, text}`."
  def count_marks(most) do
    step = Enum.find(steps(), &(&1 * 4 >= most))
    for n <- 0..max(ceil(most / step), 1), do: {n * step, to_string(n * step)}
  end

  defp steps, do: for(power <- 0..8, n <- [1, 2, 5], do: n * 10 ** power)

  @time_steps [15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14_400, 21_600, 43_200, 86_400]

  @doc "The same for a chart of times in seconds."
  def time_marks(most) do
    step = Enum.find(@time_steps, &(&1 * 4 >= most)) || ceil(most / 4 / 86_400) * 86_400
    for n <- 0..max(ceil(most / step), 1), do: {n * step, duration(n * step)}
  end

  @doc "A time in seconds, in the words people use."
  def duration(nil), do: "None"

  def duration(seconds) do
    seconds = round(seconds)
    minutes = div(seconds, 60)
    hours = div(minutes, 60)

    cond do
      seconds == 0 -> "0 s"
      seconds < 60 -> "#{seconds} s"
      minutes < 10 -> join(minutes, "min", rem(seconds, 60), "s")
      hours == 0 -> "#{minutes} min"
      hours < 48 -> join(hours, "h", rem(minutes, 60), "min")
      true -> join(div(hours, 24), "d", rem(hours, 24), "h")
    end
  end

  defp join(big, unit, 0, _), do: "#{big} #{unit}"
  defp join(big, unit, small, small_unit), do: "#{big} #{unit} #{small} #{small_unit}"

  @doc "How many ratings were good, such as `18 of 20`."
  def rated(%{rated: 0}), do: "None"
  def rated(%{good: good, rated: rated}), do: "#{good} of #{rated}"
end
