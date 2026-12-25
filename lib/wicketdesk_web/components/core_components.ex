defmodule WicketdeskWeb.CoreComponents do
  @moduledoc "Small building blocks shared by every page. Styles are in app.css."
  use Phoenix.Component
  use Gettext, backend: WicketdeskWeb.Gettext

  alias Phoenix.LiveView.JS

  attr :flash, :map, required: true
  attr :kind, :atom, values: [:info, :error], required: true

  def flash(assigns) do
    ~H"""
    <div
      :if={message = Phoenix.Flash.get(@flash, @kind)}
      id={"flash-#{@kind}"}
      role={if @kind == :error, do: "alert", else: "status"}
      class={["flash", @kind == :error && "flash-error"]}
    >
      <p>{message}</p>
      <button
        type="button"
        aria-label="Close message"
        phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> JS.hide(to: "#flash-#{@kind}")}
      >
        &times;
      </button>
    </div>
    """
  end

  @doc "A button, or a link that looks like one when given `href`, `navigate` or `patch`."
  attr :variant, :string, values: ["primary", nil], default: nil
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(href navigate patch method name value disabled type)
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    assigns =
      assign(assigns, :class, assigns.class || ["button", assigns.variant && "button-primary"])

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@class} {@rest}>{render_slot(@inner_block)}</.link>
      """
    else
      ~H"""
      <button class={@class} {@rest}>{render_slot(@inner_block)}</button>
      """
    end
  end

  @doc "A labelled field. Errors and hints are linked to it for screen readers."
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, required: true
  attr :hint, :string, default: nil
  attr :value, :any
  attr :type, :string, default: "text", values: ~w(email password select text textarea)
  attr :field, Phoenix.HTML.FormField
  attr :errors, :list, default: []
  attr :options, :list, default: []

  attr :rest, :global,
    include: ~w(autocomplete disabled maxlength placeholder readonly required rows)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error/1))
    |> assign_new(:name, fn -> field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  # A typed password is never sent back in the page.
  def input(%{type: "password", value: value} = assigns) when value not in [nil, ""] do
    assigns |> assign(:value, nil) |> input()
  end

  def input(assigns) do
    described_by =
      Enum.join(
        [assigns.hint && "#{assigns.id}-hint", assigns.errors != [] && "#{assigns.id}-error"]
        |> Enum.filter(& &1),
        " "
      )

    assigns =
      assign(assigns,
        invalid: assigns.errors != [] && "true",
        described_by: if(described_by != "", do: described_by)
      )

    ~H"""
    <div>
      <label for={@id}>{@label}</label>
      <select
        :if={@type == "select"}
        id={@id}
        name={@name}
        class="field"
        aria-invalid={@invalid}
        aria-describedby={@described_by}
        {@rest}
      >
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <textarea
        :if={@type == "textarea"}
        id={@id}
        name={@name}
        class="field"
        aria-invalid={@invalid}
        aria-describedby={@described_by}
        {@rest}
      >{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      <input
        :if={@type not in ["select", "textarea"]}
        type={@type}
        id={@id}
        name={@name}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class="field"
        aria-invalid={@invalid}
        aria-describedby={@described_by}
        {@rest}
      />
      <p :if={@hint} id={"#{@id}-hint"} class="quiet text-sm">{@hint}</p>
      <div :if={@errors != []} id={"#{@id}-error"}>
        <.error :for={message <- @errors}>{@label} {message}.</.error>
      </div>
    </div>
    """
  end

  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="error">{render_slot(@inner_block)}</p>
    """
  end

  slot :inner_block, required: true
  slot :subtitle

  def header(assigns) do
    ~H"""
    <div class="mb-5">
      <h1>{render_slot(@inner_block)}</h1>
      <p :for={subtitle <- @subtitle} class="quiet">{render_slot(subtitle)}</p>
    </div>
    """
  end

  @doc "Turns a form error into a sentence, with the right plural."
  def translate_error({message, opts}) do
    if count = opts[:count] do
      Gettext.dngettext(WicketdeskWeb.Gettext, "errors", message, message, count, opts)
    else
      Gettext.dgettext(WicketdeskWeb.Gettext, "errors", message, opts)
    end
  end
end
