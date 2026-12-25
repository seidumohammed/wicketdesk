defmodule WicketdeskWeb.ChatHTML do
  use WicketdeskWeb, :html

  alias Wicketdesk.Chats.{Message, Rating}

  # assets/js/chat.ts fills this in. Text always goes in as text, never HTML.
  def show(assigns) do
    ~H"""
    <main id="chat" class="customer-chat" data-key={@company.chat_key} data-framed={@framed?}>
      <header>
        <div>
          <h1>{@company.name}</h1>
          <p id="chat-status" class="quiet" role="status">Connecting</p>
        </div>
        <button :if={@framed?} id="chat-close" type="button" class="button">Close</button>
      </header>

      <div id="chat-scroll" class="chat-scroll" role="log" tabindex="0" aria-label="Messages">
        <p id="chat-welcome" class="quiet">
          Write to us here. You do not need an account.
          <a href={~p"/privacy"} target="_blank">How your chat is stored</a>
        </p>
        <ol id="chat-messages" class="messages"></ol>
      </div>
      <p id="chat-typing" class="typing" aria-live="polite"></p>

      <form id="chat-rating" class="rating" hidden>
        <p id="chat-rating-question" class="font-bold">How did we do?</p>
        <div role="group" aria-labelledby="chat-rating-question">
          <button type="button" class="button" data-good="true" aria-pressed="false">Good</button>
          <button type="button" class="button" data-good="false" aria-pressed="false">
            Not good
          </button>
        </div>
        <div id="chat-rating-more" hidden>
          <label for="chat-rating-comment">Anything to add? (optional)</label>
          <textarea
            id="chat-rating-comment"
            class="field"
            rows="2"
            maxlength={Rating.longest_comment()}
          ></textarea>
          <button class="button">Send comment</button>
        </div>
        <p id="chat-rating-result" role="status"></p>
      </form>
      <div id="chat-closed" class="notice closed-notice" role="status" hidden>
        <p id="chat-closed-when" class="font-bold"></p>
        <p id="chat-closed-message" class="whitespace-pre-line"></p>
      </div>
      <form id="chat-form" class="composer">
        <div id="chat-name-row" class="composer-name">
          <label for="chat-name">Your name (optional)</label>
          <input id="chat-name" class="field" maxlength="80" autocomplete="given-name" />
        </div>
        <div id="chat-contact-row" class="composer-name" hidden>
          <label for="chat-contact">Email or phone, if you may not come back here (optional)</label>
          <input id="chat-contact" class="field" maxlength="160" autocomplete="email" />
        </div>
        <label for="chat-body" class="sr-only">Message</label>
        <textarea
          id="chat-body"
          class="field"
          rows="2"
          maxlength={Message.max_length()}
          placeholder="Type a message"
          required
        ></textarea>
        <button class="button button-primary">Send</button>
      </form>
      <noscript><p class="notice">This chat needs JavaScript to work.</p></noscript>
    </main>
    """
  end
end
