defmodule WicketdeskWeb.DemoHTML do
  use WicketdeskWeb, :html

  @plants [
    {"Monstera", "Likes bright shade", "£24", "#0b6b5d",
     "M32 58V30M32 40C14 40 10 26 12 14c14 0 20 10 20 26Zm0-4c0-16 6-24 20-24 2 14-6 24-20 24Z"},
    {"Snake plant", "Hard to kill", "£18", "#3c7d4f",
     "M26 58C20 40 22 22 26 8c6 14 6 34 4 50Zm10 0c-2-14 0-30 6-42 4 14 2 30-2 42Z"},
    {"Boston fern", "Loves damp air", "£15", "#4f8a3a",
     "M32 58C30 38 20 26 8 24M32 58C32 36 32 22 32 8M32 58C34 38 44 26 56 24"}
  ]

  # The chat box is added with the same line of code that real websites use.
  def shop(assigns) do
    assigns = Map.put(assigns, :plants, @plants)

    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>Bramble &amp; Co</title>
        <link rel="icon" type="image/svg+xml" href={~p"/images/icon.svg"} />
        <link rel="stylesheet" href={~p"/assets/css/app.css"} />
        <script async src={~p"/assets/js/widget.js"} data-company={@current_scope.company.chat_key}>
        </script>
      </head>
      <body class="shop">
        <p class="shop-note">A made-up shop. Nothing here is for sale.</p>
        <main>
          <h1>Bramble &amp; Co</h1>
          <p>Houseplants, delivered in their pots.</p>
          <ul>
            <li :for={{name, note, price, colour, shape} <- @plants}>
              <svg viewBox="0 0 64 64" aria-hidden="true">
                <path
                  d={shape}
                  fill={if name == "Boston fern", do: "none", else: colour}
                  stroke={colour}
                  stroke-width="3"
                  stroke-linecap="round"
                />
              </svg>
              <strong>{name}</strong>
              <span class="quiet">{note}</span>
              <span>{price}</span>
            </li>
          </ul>
        </main>
      </body>
    </html>
    """
  end
end
