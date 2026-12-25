// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

// Follows new messages, unless the person has scrolled up to read.
const StayAtEnd = {
  mounted() {
    this.el.scrollTop = this.el.scrollHeight
  },
  beforeUpdate() {
    this.nearEnd = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight < 80
  },
  updated() {
    if(this.nearEnd) this.el.scrollTop = this.el.scrollHeight
  },
}

// How long each customer in the queue has waited, and how long until the chats
// of someone offline move on. The server sends the times when they
// joined and what time it is, because this computer's clock may be wrong. This
// sits on a part of the page that is always there, so that it compares the
// clocks when the page opens and not when a customer appears.
const LATE_AFTER_S = 180
const WaitingTimes = {
  mounted() {
    this.ahead = Date.parse(this.el.dataset.now) - Date.now()
    this.timer = setInterval(() => this.show(), 1000)
    this.show()
  },
  updated() {
    this.show()
  },
  destroyed() {
    clearInterval(this.timer)
  },
  show() {
    for(const time of this.el.querySelectorAll("[data-until]")) {
      const left = Date.parse(time.dataset.until) - Date.now() - this.ahead
      const seconds = Math.max(Math.ceil(left / 1000), 0)
      time.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    }
    for(const time of this.el.querySelectorAll("[data-since]")) {
      const waited = Date.now() + this.ahead - Date.parse(time.dataset.since)
      const seconds = Math.max(Math.floor(waited / 1000), 0)
      const minutes = Math.floor(seconds / 60)
      const late = seconds >= LATE_AFTER_S
      const text = minutes < 60
        ? `${minutes}:${String(seconds % 60).padStart(2, "0")}`
        : `${Math.floor(minutes / 60)} h ${minutes % 60} min`
      time.textContent = late ? `${text}, long wait` : text
      time.closest("li").classList.toggle("late", late)
    }
  },
}

// For replies and private notes. LiveView hands unsent text back after a lost connection, but not after a
// page reload, and it reloads by itself when a proxy closes the connection. So
// this tab keeps a copy, with the ID that stops the reply being saved twice.
const WritingBox = {
  mounted() {
    this.key = `wicketdesk:${this.el.dataset.staff}:${this.el.id}`
    this.id = () => this.el.form.elements[`${this.el.dataset.kind}[client_id]`]
    this.restore()
    this.el.addEventListener("input", () => this.remember())
    // While someone is composing, for example in Japanese, Enter picks a word.
    this.el.addEventListener("keydown", event => {
      if(event.key !== "Enter" || event.shiftKey || event.isComposing) return
      event.preventDefault()
      this.el.form.requestSubmit()
    })
    this.handleEvent("text_saved", ({id}) => {
      if(id !== this.el.id) return
      this.el.value = ""
      this.remember()
    })
    // A saved reply goes in where the cursor is, and Undo takes it out again.
    this.handleEvent("insert_text", ({id, text}) => {
      if(id !== this.el.id) return
      this.el.focus()
      if(!document.execCommand("insertText", false, text)) {
        this.el.setRangeText(text, this.el.selectionStart, this.el.selectionEnd, "end")
        this.el.dispatchEvent(new Event("input", {bubbles: true}))
      }
    })
  },
  restore() {
    try {
      const saved = JSON.parse(sessionStorage.getItem(this.key))
      if(!saved || this.el.value) return
      this.id().value = saved.client_id
      this.el.value = saved.body
      this.pushEvent("recover_draft", {[this.el.dataset.kind]: saved})
    } catch {
      // Storage can be switched off. Writing still works without the copy.
    }
  },
  remember() {
    try {
      const {value: body} = this.el
      if(!body) return sessionStorage.removeItem(this.key)
      sessionStorage.setItem(this.key, JSON.stringify({client_id: this.id().value, body}))
    } catch {
      // As above.
    }
  },
}

const liveSocket = new LiveSocket("/live", Socket, {
  // Phoenix suggests 2500. A slow phone can need longer, and once a tab falls
  // back it stays on the slower method.
  longPollFallbackMs: 10000,
  heartbeatIntervalMs: 10_000,
  // Someone who works in another tab is still at their desk.
  reconnectWhenHidden: true,
  params: {_csrf_token: csrfToken},
  hooks: {StayAtEnd, WritingBox, WaitingTimes},
})

// Keeps a background tab connected, or its owner would lose their chats.
const heartbeat = new Worker("/assets/js/heartbeat.js")
heartbeat.onmessage = () => {
  const socket = liveSocket.getSocket()
  if(socket.ping(() => {}) || !document.hidden) return
  if(socket.connectionState() === "closed") socket.disconnect(() => socket.connect())
}

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#0b6b5d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

window.addEventListener("wicketdesk:clear", event => event.target.value = "")

// "Copy link" button. Selecting the text first means the person can still copy
// it by hand if the browser refuses.
window.addEventListener("wicketdesk:copy", async event => {
  const button = event.detail.dispatcher
  event.target.select()
  try {
    await navigator.clipboard.writeText(event.target.value)
    button.textContent = "Copied"
  } catch {
    event.target.focus()
    button.textContent = "Link selected, copy it now"
  }
})

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

