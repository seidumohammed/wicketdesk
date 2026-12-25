defmodule WicketdeskWeb.DemoLive do
  @moduledoc """
  A made-up shop next to its inbox, so one visitor can play both parts.

  Both sides are ordinary pages in frames. After 10 quiet minutes the browser
  closes them, because an open page keeps a free server awake.
  """
  use WicketdeskWeb, :live_view

  alias Wicketdesk.Demo

  @quiet_minutes 10

  @impl true
  def mount(_params, _session, socket) do
    company = socket.assigns.current_scope.company
    if connected?(socket), do: Demo.subscribe(company.id)

    {:ok,
     assign(socket,
       page_title: "Demo",
       side: "shop",
       note: nil,
       quiet_minutes: @quiet_minutes,
       ends_at: DateTime.to_iso8601(company.demo_ends_at)
     )}
  end

  @impl true
  def handle_info(:demo_ended, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "That demo has ended and its messages are deleted.")
     |> redirect(to: ~p"/")}
  end

  @impl true
  def handle_event("show", %{"side" => side}, socket) when side in ~w(shop inbox),
    do: {:noreply, assign(socket, side: side)}

  def handle_event("add_customer", _params, socket) do
    note =
      case Demo.add_customer(socket.assigns.current_scope) do
        {:ok, _} -> "A made-up customer has written. Look in the inbox."
        {:error, {:too_many, _}} -> "This demo has had enough new customers."
        {:error, _} -> "That did not work."
      end

    {:noreply, assign(socket, note: note)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <main
      id="demo"
      class="demo"
      phx-hook="DemoStage"
      data-ends-at={@ends_at}
      data-quiet-minutes={@quiet_minutes}
    >
      <header>
        <h1>Wicketdesk demo</h1>
        <p>
          Write as a customer in the shop, then answer in the inbox. Only you can see this copy.
          <span id="demo-time" phx-update="ignore"></span>
        </p>
        <div class="demo-actions">
          <.button phx-click="add_customer">Add a made-up customer</.button>
          <.link href={~p"/sign-out"} method="delete" class="button">End demo</.link>
        </div>
        <p role="status" class="quiet">{@note}</p>
      </header>

      <div class="flashes" aria-live="polite">
        <.flash kind={:error} flash={@flash} />
      </div>

      <div class="demo-sides" role="group" aria-label="Side to show">
        <button
          :for={{side, name} <- [{"shop", "Shop"}, {"inbox", "Inbox"}]}
          phx-click="show"
          phx-value-side={side}
          aria-pressed={to_string(@side == side)}
        >
          {name}
        </button>
      </div>

      <div class={["demo-stage", "demo-shows-#{@side}"]}>
        <div id="demo-frames" phx-update="ignore">
          <iframe src={~p"/demo/shop"} title="The made-up shop"></iframe>
          <iframe src={~p"/inbox"} title="The support inbox"></iframe>
        </div>
      </div>

      <div id="demo-paused" class="demo-paused" phx-update="ignore" hidden>
        <h2>Paused after {@quiet_minutes} quiet minutes</h2>
        <p>Your messages are still here.</p>
        <button type="button" class="button button-primary">Carry on</button>
      </div>
    </main>
    """
  end
end
