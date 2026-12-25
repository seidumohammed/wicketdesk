// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import {onActivity, reportActivity} from "./activity"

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

// LiveView hands an unsent reply back after a lost connection, but not after a
// page reload, and it reloads by itself when a proxy closes the connection. So
// this tab keeps a copy, with the ID that stops the reply being saved twice.
const ReplyBox = {
  mounted() {
    this.key = `wicketdesk:${this.el.dataset.staff}:${this.el.id}`
    this.id = () => this.el.form.elements["reply[client_id]"]
    this.restore()
    this.el.addEventListener("input", () => this.remember())
    // While someone is composing, for example in Japanese, Enter picks a word.
    this.el.addEventListener("keydown", event => {
      if(event.key !== "Enter" || event.shiftKey || event.isComposing) return
      event.preventDefault()
      this.el.form.requestSubmit()
    })
    this.handleEvent("reply_sent", () => {
      this.el.value = ""
      this.remember()
    })
  },
  restore() {
    try {
      const saved = JSON.parse(sessionStorage.getItem(this.key))
      if(!saved || this.el.value) return
      this.id().value = saved.client_id
      this.el.value = saved.body
      this.pushEvent("recover_draft", {reply: saved})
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

// The demo: how long is left, and closing the frames when nobody is there.
// Clocks are compared rather than counted, because hidden tabs run slowly.
const DemoStage = {
  mounted() {
    const endsAt = Date.parse(this.el.dataset.endsAt)
    const quietMs = this.el.dataset.quietMinutes * 60_000
    const time = document.getElementById("demo-time")
    const paused = document.getElementById("demo-paused")
    let lastUsed = Date.now()

    this.stopListening = onActivity(() => { lastUsed = Date.now() })
    paused.querySelector("button").addEventListener("click", () => location.reload())

    const check = () => {
      const minutes = Math.max(Math.ceil((endsAt - Date.now()) / 60_000), 0)
      const text = `It is deleted in ${minutes} ${minutes === 1 ? "minute" : "minutes"}.`
      if(time.textContent !== text) time.textContent = text
      if(Date.now() - lastUsed < quietMs) return
      clearInterval(this.timer)
      document.getElementById("demo-frames").replaceChildren()
      paused.hidden = false
      liveSocket.disconnect()
    }
    check()
    this.timer = setInterval(check, 5000)
  },
  destroyed() {
    clearInterval(this.timer)
    this.stopListening()
  },
}

if("demo" in document.body.dataset) reportActivity()

const liveSocket = new LiveSocket("/live", Socket, {
  // Phoenix suggests 2500. A slow phone can need longer, and once a tab falls
  // back it stays on the slower method.
  longPollFallbackMs: 10000,
  params: {_csrf_token: csrfToken},
  hooks: {StayAtEnd, ReplyBox, DemoStage},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#0b6b5d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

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

