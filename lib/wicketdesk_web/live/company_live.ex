defmodule WicketdeskWeb.CompanyLive do
  use WicketdeskWeb, :live_view

  alias Wicketdesk.Accounts.Roles
  alias Wicketdesk.{Companies, TimeZones}
  alias Wicketdesk.Companies.Company

  @impl true
  def mount(_params, _session, socket) do
    company = Companies.get_company(socket.assigns.current_scope)

    {:ok,
     socket
     |> assign(page_title: "Company", company: company, time_zones: TimeZones.all())
     |> assign(form: to_form(Company.changeset(company, %{})), website: website_form())}
  end

  @impl true
  def handle_event("check", %{"company" => attrs}, socket) do
    changeset = Company.changeset(socket.assigns.company, attrs)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("save", %{"company" => attrs}, socket) do
    case Companies.update_company(socket.assigns.current_scope, attrs) do
      {:ok, company} ->
        scope = %{socket.assigns.current_scope | company: company}

        {:noreply,
         socket
         |> assign(company: company, current_scope: scope)
         |> assign(form: to_form(Company.changeset(company, %{})))
         |> put_flash(:info, "Company details saved.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, :not_allowed} ->
        {:noreply, put_flash(socket, :error, "You can no longer change these details.")}
    end
  end

  def handle_event("add_website", %{"website" => %{"address" => address}}, socket) do
    case Companies.add_website(socket.assigns.current_scope, address) do
      {:ok, company} ->
        {:noreply, assign(socket, company: company, website: website_form())}

      {:error, message} when is_binary(message) ->
        {:noreply, assign(socket, website: website_form(address, message))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Only owners can change this list.")}
    end
  end

  def handle_event("remove_website", %{"address" => address}, socket) do
    case Companies.remove_website(socket.assigns.current_scope, address) do
      {:ok, company} -> {:noreply, assign(socket, company: company)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Only owners can change this list.")}
    end
  end

  defp website_form(address \\ "", error \\ nil) do
    errors = if error, do: [address: {error, []}], else: []
    to_form(%{"address" => address}, as: "website", errors: errors)
  end

  # The plain address of the script never changes, so it can be copied once.
  defp snippet(company) do
    ~s(<script async src="#{url(~p"/")}assets/js/widget.js" data-company="#{company.chat_key}"></script>)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:company}>
      <.header>Company</.header>
      <div class="grid items-start gap-6 lg:grid-cols-[1fr_20rem]">
        <section class="panel" aria-labelledby="chat-box-title">
          <h2 id="chat-box-title">Chat box for your website</h2>
          <p>Add your website here first. Browsers will not show the chat box anywhere else.</p>

          <ul :if={@company.websites != []} class="rows mt-3">
            <li :for={website <- @company.websites}>
              <span class="min-w-0 break-words font-bold">{website}</span>
              <.button
                :if={Roles.can_edit_websites?(@current_scope.user.role)}
                phx-click="remove_website"
                phx-value-address={website}
                aria-label={"Remove #{website}"}
              >
                Remove
              </.button>
            </li>
          </ul>
          <p :if={@company.websites == []} class="notice mt-3">No websites yet.</p>

          <.form
            :if={
              Roles.can_edit_websites?(@current_scope.user.role) and
                length(@company.websites) < Companies.most_websites()
            }
            for={@website}
            id="website-form"
            phx-submit="add_website"
            class="stack mt-4 max-w-md"
          >
            <.input
              field={@website[:address]}
              label="Website address"
              hint="For example shop.example. Add www.shop.example too if you use both."
              autocomplete="off"
              required
            />
            <.button variant="primary">Add website</.button>
          </.form>
          <p :if={not Roles.can_edit_websites?(@current_scope.user.role)} class="quiet mt-3">
            Only owners can change this list.
          </p>

          <div class="mt-6">
            <label for="snippet">Then paste this line into your pages</label>
            <textarea id="snippet" class="field snippet" rows="4" readonly>{snippet(@company)}</textarea>
            <.button
              type="button"
              class="button mt-2"
              phx-click={JS.dispatch("wicketdesk:copy", to: "#snippet")}
            >
              Copy
            </.button>
          </div>
        </section>

        <section class="panel" aria-labelledby="details-title">
          <h2 id="details-title">Details</h2>
          <.form for={@form} id="company-form" phx-change="check" phx-submit="save" class="stack">
            <.input field={@form[:name]} label="Company name" required />
            <.input
              field={@form[:time_zone]}
              type="select"
              label="Time zone"
              hint="Opening hours and reports will use it."
              options={@time_zones}
            />
            <.input
              field={@form[:chat_limit]}
              type="select"
              label="Chats for each person"
              hint="New customers wait in the queue when everyone has this many."
              options={Enum.to_list(Company.chat_limits())}
            />
            <.button variant="primary" phx-disable-with="Saving">Save</.button>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
