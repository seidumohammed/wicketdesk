// The chat button that a company adds to its own website with one line:
//
//     <script async src=".../assets/js/widget.js" data-company="KEY"></script>
//
// This file runs on other people's pages, so it stays small, keeps its styles
// to itself and never reads the page. The chat is in a frame, which neither
// side can look into. The frame opens only when someone asks for it.

const script = document.currentScript as HTMLScriptElement | null
const NAME = "wicketdesk-chat"
const SLOW_MS = 10_000

const STYLES = `
:host { all: initial; }
[hidden] { display: none !important; }
button { font: 600 16px/1.2 system-ui, sans-serif; cursor: pointer; }
button:focus-visible { outline: 3px solid #0b6b5d; outline-offset: 3px; }
.open {
  position: fixed; right: 16px; bottom: 16px; z-index: 2147483000;
  min-height: 48px; padding: 0 20px; border: 2px solid #fff; border-radius: 24px;
  background: #0b6b5d; color: #fff; box-shadow: 0 2px 10px rgb(0 0 0 / .25);
}
.count {
  margin-left: 8px; padding: 2px 8px; border-radius: 12px;
  background: #ff9b7a; color: #17262b;
}
.panel {
  position: fixed; right: 16px; bottom: 16px; z-index: 2147483000;
  width: 370px; height: min(600px, calc(100dvh - 32px)); overflow: hidden;
  background: #fff; border: 1px solid #7a8b90; border-radius: 10px;
  box-shadow: 0 6px 30px rgb(0 0 0 / .25);
}
iframe { width: 100%; height: 100%; border: 0; display: block; }
.wait { padding: 24px; color: #17262b; font: 16px/1.5 system-ui, sans-serif; }
.wait p { margin: 0 0 16px; }
.wait button {
  min-height: 44px; padding: 0 16px; border: 1px solid #7a8b90; border-radius: 6px;
  background: #fff; color: #17262b;
}
@media (max-width: 480px) {
  .panel { inset: 0; width: 100%; height: 100%; border: 0; border-radius: 0; }
}`

function make<K extends keyof HTMLElementTagNameMap>(
  tag: K, className: string, text = "",
): HTMLElementTagNameMap[K] {
  const element = document.createElement(tag)
  element.className = className
  element.textContent = text
  return element
}

// Remembers for this visit whether the chat is in use and how many replies
// have been seen, so that moving to another page of the shop changes nothing.
const memory = {
  get(name: "state" | "seen"): string | null {
    try {
      return sessionStorage.getItem(`${NAME}:${name}`)
    } catch {
      return null
    }
  },
  set(name: "state" | "seen", value: string): void {
    try {
      sessionStorage.setItem(`${NAME}:${name}`, value)
    } catch {
      // Storage is blocked. The chat still works on this page.
    }
  },
}

function start(server: string, company: string): void {
  const host = document.createElement(NAME)
  const root = host.attachShadow({mode: "closed"})
  // Made here rather than in a <style> tag, which strict websites block.
  const sheet = new CSSStyleSheet()
  sheet.replaceSync(STYLES)
  root.adoptedStyleSheets = [sheet]

  const button = make("button", "open", "Chat with us")
  button.type = "button"
  const count = make("span", "count")
  count.hidden = true
  button.append(count)

  const panel = make("div", "panel")
  panel.hidden = true
  panel.setAttribute("role", "dialog")
  panel.setAttribute("aria-label", "Chat")
  const wait = make("div", "wait")
  const waitText = make("p", "", "Opening the chat")
  waitText.setAttribute("role", "status")
  const giveUp = make("button", "", "Close")
  giveUp.type = "button"
  wait.append(waitText, giveUp)
  panel.append(wait)
  root.append(button, panel)

  let frame: HTMLIFrameElement | null = null
  let ready = false
  let replies = 0
  let seen = Number(memory.get("seen"))

  function load(): void {
    if (frame) return
    frame = document.createElement("iframe")
    frame.title = "Chat"
    frame.src = `${server}/embed/${encodeURIComponent(company)}`
    // Hidden until it answers, so a refused frame never shows the browser's
    // own error page.
    frame.hidden = true
    panel.append(frame)
    setTimeout(() => {
      if (ready) return
      waitText.textContent = "The chat is not available at the moment."
      console.warn(`Wicketdesk: the chat did not open. Check that ${location.origin} is on ` +
        "the list of websites on your Company page, and that the company key is right.")
    }, SLOW_MS)
  }

  function tellOpened(): void {
    frame?.contentWindow?.postMessage({type: "wicketdesk:opened"}, server)
  }

  function open(focus: boolean): void {
    load()
    panel.hidden = false
    button.hidden = true
    showUnread()
    memory.set("state", "open")
    if (!focus) return
    if (ready) {
      frame!.focus()
      tellOpened()
    } else {
      giveUp.focus()
    }
  }

  function close(): void {
    panel.hidden = true
    button.hidden = false
    button.focus()
    memory.set("state", "closed")
  }

  function showUnread(): void {
    if (!panel.hidden && replies > seen) {
      seen = replies
      memory.set("seen", String(seen))
    }
    const unread = Math.max(replies - seen, 0)
    count.hidden = unread === 0
    count.textContent = unread === 1 ? "1 new reply" : `${unread} new replies`
  }

  button.addEventListener("click", () => open(true))
  giveUp.addEventListener("click", close)
  panel.addEventListener("keydown", event => {
    if (event.key === "Escape") close()
  })

  // Other frames on the page can send messages too, so only ours count.
  window.addEventListener("message", event => {
    if (!frame || event.source !== frame.contentWindow || event.origin !== server) return
    switch (event.data?.type) {
      case "wicketdesk:ready": {
        const hadFocus = root.activeElement === giveUp
        ready = true
        frame.hidden = false
        wait.hidden = true
        if (!panel.hidden && hadFocus) {
          frame.focus()
          tellOpened()
        }
        break
      }
      case "wicketdesk:close":
        close()
        break
      case "wicketdesk:replies":
        replies = Number(event.data.count) || 0
        showUnread()
        break
    }
  })

  document.body.append(host)
  const before = memory.get("state")
  if (before === "open") open(false)
  else if (before === "closed") load()
}

const company = script?.dataset.company
if (!company) {
  console.warn("Wicketdesk: the script needs data-company. Copy the line from your Company page.")
} else if (!document.querySelector(NAME)) {
  const server = new URL(script!.src).origin
  if (document.body) start(server, company)
  else document.addEventListener("DOMContentLoaded", () => start(server, company))
}
