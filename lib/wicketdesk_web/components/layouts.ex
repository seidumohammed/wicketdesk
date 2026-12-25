defmodule WicketdeskWeb.Layouts do
  @moduledoc "The frames around every page."
  use WicketdeskWeb, :html

  alias Wicketdesk.Accounts.Roles

  embed_templates "layouts/*"

  @doc "For signed-in staff."
  attr :flash, :map, required: true
  attr :current_scope, :map, required: true
  attr :active, :atom, required: true
  attr :full, :boolean, default: false, doc: "fills the window, for the inbox"
  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <a href="#main" class="skip">Skip to content</a>
    <header class={["top", @full && "top-slim"]}>
      <.brand href={~p"/inbox"} />
      <nav aria-label="Main">
        <.link navigate={~p"/inbox"} aria-current={@active == :inbox && "page"}>Inbox</.link>
        <.link navigate={~p"/search"} aria-current={@active == :search && "page"}>Search</.link>
        <.link
          :if={Roles.can_see_reports?(@current_scope.user.role)}
          navigate={~p"/reports/now"}
          aria-current={@active == :reports && "page"}
        >
          Reports
        </.link>
        <.link navigate={~p"/team"} aria-current={@active == :team && "page"}>Team</.link>
        <.link
          :if={Roles.can_edit_company?(@current_scope.user.role)}
          navigate={~p"/company"}
          aria-current={@active == :company && "page"}
        >
          Company
        </.link>
        <.link href={~p"/account"} aria-current={@active == :account && "page"}>Account</.link>
      </nav>
      <div class="who">
        <span>
          <strong>{@current_scope.company.name}</strong>
          <span class="quiet">{@current_scope.user.name}, {@current_scope.user.role}</span>
        </span>
        <.link href={~p"/sign-out"} method="delete" class="button">Sign out</.link>
      </div>
    </header>
    <main id="main" class={if @full, do: "full", else: "page"}>{render_slot(@inner_block)}</main>
    <.flash_group flash={@flash} />
    """
  end

  @doc "For visitors who have not signed in."
  attr :flash, :map, required: true
  slot :inner_block, required: true

  def public(assigns) do
    ~H"""
    <header class="top"><.brand href={~p"/"} /></header>
    <main id="main" class="page">{render_slot(@inner_block)}</main>
    <footer class="bottom"><.link href={~p"/privacy"}>Privacy</.link></footer>
    <.flash_group flash={@flash} />
    """
  end

  @doc "One short form in the middle of the page."
  attr :flash, :map, required: true
  attr :title, :string, required: true
  attr :panel, :boolean, default: true, doc: "false for a page with only a few words"
  slot :intro
  slot :inner_block
  slot :footer

  def narrow(assigns) do
    ~H"""
    <.public flash={@flash}>
      <div class="mx-auto max-w-sm">
        <h1>{@title}</h1>
        <p :for={intro <- @intro} class="quiet mt-1">{render_slot(intro)}</p>
        <div :if={@panel} class="panel mt-5">{render_slot(@inner_block)}</div>
        <p :for={footer <- @footer} class="mt-4">{render_slot(footer)}</p>
      </div>
    </.public>
    """
  end

  attr :href, :string, required: true

  # The mark is a service window with its shutter half open.
  defp brand(assigns) do
    ~H"""
    <.link href={@href} class="brand">
      <svg viewBox="0 0 24 24" width="26" height="26" aria-hidden="true">
        <rect x="2" y="2" width="20" height="20" rx="4" fill="currentColor" />
        <rect x="6" y="6" width="12" height="4" fill="#fff" opacity=".45" />
        <rect x="6" y="11" width="12" height="5" fill="#fff" />
        <rect x="4" y="17" width="16" height="2" fill="#ff9b7a" />
      </svg>
      Wicketdesk
    </.link>
    """
  end

  attr :flash, :map, required: true

  def flash_group(assigns) do
    ~H"""
    <div id="flash-group" class="flashes" aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
      <div
        id="connection-lost"
        class="flash flash-error"
        phx-disconnected={JS.remove_attribute("hidden")}
        phx-connected={JS.set_attribute({"hidden", ""})}
        hidden
      >
        Connection lost. Trying to reconnect.
      </div>
    </div>
    """
  end
end
