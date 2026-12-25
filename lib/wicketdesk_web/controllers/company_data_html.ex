defmodule WicketdeskWeb.CompanyDataHTML do
  use WicketdeskWeb, :html

  def show(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:company}>
      <.header>
        Company data
        <:subtitle>Take a copy, or delete everything. Only owners can open this page.</:subtitle>
      </.header>
      <div class="grid max-w-3xl items-start gap-6">
        <section class="panel" aria-labelledby="download-title">
          <h2 id="download-title">Download everything</h2>
          <p>
            One JSON file with your staff, settings, saved replies, activity log and every chat,
            including private notes and customers' contact details. Keep it somewhere safe.
          </p>
          <form action={~p"/company/data/download"} method="post" class="stack mt-4 max-w-md">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <.password id="download-password" error={@download_error} />
            <.button>Download</.button>
          </form>
        </section>

        <section class="panel" aria-labelledby="one-title">
          <h2 id="one-title">Delete one customer's chat</h2>
          <p>
            Open the chat from the <.link navigate={~p"/inbox"}>inbox</.link>
            or <.link navigate={~p"/search"}>search</.link>, then choose "Delete this chat" at the end
            of its details. Managers can do this too.
          </p>
        </section>

        <section class="panel" aria-labelledby="delete-title">
          <h2 id="delete-title">Delete the company</h2>
          <p>
            This deletes {@current_scope.company.name} with every account, chat and setting. Everyone
            is signed out and your chat box stops working. It cannot be undone, so download a copy first.
          </p>
          <form action={~p"/company/data/delete"} method="post" class="stack mt-4 max-w-md">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <.input
              id="delete-name"
              name="name"
              label={"Type #{@current_scope.company.name} to confirm"}
              value=""
              autocomplete="off"
              required
            />
            <.password id="delete-password" error={@delete_error} />
            <.button class="button button-danger">Delete the company for good</.button>
          </form>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :error, :string, required: true

  defp password(assigns) do
    ~H"""
    <.input
      id={@id}
      name="password"
      type="password"
      label="Your password"
      value=""
      autocomplete="current-password"
      required
    />
    <div :if={@error} role="alert">
      <.error>{@error}</.error>
    </div>
    """
  end
end
