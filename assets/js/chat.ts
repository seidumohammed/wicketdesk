// The customer's chat page.

import {Socket} from "phoenix"
import {ChatClient} from "./chat/client"
import type {Message, Pending} from "./chat/conversation"
import {addLinked} from "./chat/links"
import {openChatStorage} from "./chat/storage"

function find<T extends HTMLElement>(id: string): T {
  return document.getElementById(id) as T
}

const page = find("chat")
const list = find("chat-messages")
const scroll = find("chat-scroll")
const status = find("chat-status")
const typing = find("chat-typing")
const form = find<HTMLFormElement>("chat-form")
const nameField = find<HTMLInputElement>("chat-name")
const contactField = find<HTMLInputElement>("chat-contact")
const bodyField = find<HTMLTextAreaElement>("chat-body")

const key = page.dataset.key!
const {token, outbox, lasting} = openChatStorage(key)

const client = new ChatClient({
  socket: new Socket("/customer"),
  key,
  token,
  outbox,
  onChange: show,
})
let everConnected = false

// Rows are kept and reused, so a screen reader announces only new messages.
const rows = new Map<string, HTMLLIElement>()
let chatsBefore = 0

function rowFor(rowKey: string, message: Message | Pending): HTMLLIElement {
  let row = rows.get(rowKey)
  if (!row) {
    row = document.createElement("li")
    const sender = "sender" in message ? message.sender : "customer"
    row.className = `message ${sender === "customer" ? "message-own from-customer" : "from-staff"}`
    const who = document.createElement("p")
    who.className = sender === "customer" ? "sr-only" : "message-who"
    who.textContent = sender === "customer" ? "You" : ("sender" in message && message.name) || ""
    const body = document.createElement("p")
    body.className = "bubble"
    addLinked(body, message.body)
    const note = document.createElement("p")
    note.className = "message-note"
    row.append(who, body, note)
    rows.set(rowKey, row)
  }
  return row
}

function clock(time: string): string {
  const date = new Date(time)
  const options: Intl.DateTimeFormatOptions = {hour: "2-digit", minute: "2-digit"}
  if (date.toDateString() !== new Date().toDateString()) {
    options.day = "numeric"
    options.month = "short"
  }
  return date.toLocaleString([], options)
}

function setNote(row: HTMLLIElement, text: string, retryId?: string): void {
  const note = row.lastElementChild as HTMLElement
  if (note.dataset.text === text) return
  note.dataset.text = text
  note.textContent = text
  if (retryId) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = "link"
    button.textContent = "Try again"
    button.addEventListener("click", () => client.retry(retryId))
    note.append(" ", button)
  }
}

function show(): void {
  const {messages, pending} = client.conversation
  if (chatsBefore !== client.chatsBefore) {
    chatsBefore = client.chatsBefore
    rows.clear()
    list.replaceChildren()
  }
  const nearEnd = scroll.scrollHeight - scroll.scrollTop - scroll.clientHeight < 80

  const wanted: HTMLLIElement[] = []
  for (const message of messages) {
    const row = rowFor(message.id ?? `seq-${message.seq}`, message)
    setNote(row, message.id ? `${clock(message.sent_at)}, sent` : clock(message.sent_at))
    wanted.push(row)
  }
  for (const message of pending) {
    const row = rowFor(message.id, message)
    if (message.status === "failed") setNote(row, "Not sent.", message.id)
    else setNote(row, message.status === "saved" ? "Sent" : "Sending")
    wanted.push(row)
  }
  wanted.forEach((row, index) => {
    if (list.children[index] !== row) list.insertBefore(row, list.children[index] ?? null)
  })
  if (nearEnd) scroll.scrollTop = scroll.scrollHeight

  tellAboutReplies(messages)
  everConnected ||= client.connected
  find("chat-welcome").hidden = wanted.length > 0
  find("chat-name-row").hidden = wanted.length > 0
  showRating()
  showClosed()
  setText(typing, client.typingName ? `${client.typingName} is typing` : "")
  setText(status, statusText())
  status.classList.toggle("status-lost", everConnected && !client.connected)
}

const rating = find<HTMLFormElement>("chat-rating")
const ratingComment = find<HTMLTextAreaElement>("chat-rating-comment")
const ratingResult = find("chat-rating-result")
// Which closed chat the form is about. Another one starts it again.
let ratedVersion = 0

function showRating(): void {
  const {holder} = client
  const closed = holder?.status === "closed"
  rating.hidden = !closed
  if (!closed) return
  if (ratedVersion !== holder.version) {
    ratedVersion = holder.version
    ratingComment.value = holder.rating?.comment ?? ""
    setText(ratingResult, "")
  }
  for (const button of rating.querySelectorAll<HTMLButtonElement>("[data-good]")) {
    const chosen = String(holder.rating?.good) === button.dataset.good
    button.setAttribute("aria-pressed", String(chosen))
  }
  // Out of the way once a comment is saved, to leave room for the messages.
  find("chat-rating-more").hidden = !holder.rating || holder.rating.comment !== null
}

async function rate(good: boolean): Promise<void> {
  const saved = await client.rate(good, ratingComment.value.trim())
  setText(ratingResult, saved ? "Thank you. Your answer is saved." : "That was not saved. Try again.")
}

rating.addEventListener("click", event => {
  const button = (event.target as HTMLElement).closest<HTMLElement>("[data-good]")
  if (button) void rate(button.dataset.good === "true")
})
rating.addEventListener("submit", event => {
  event.preventDefault()
  if (client.holder?.rating) void rate(client.holder.rating.good)
})

// Someone who is already talking to a person need not know the hours.
function closedNow(): boolean {
  return client.opening?.open === false && client.holder?.status !== "assigned"
}

function showClosed(): void {
  const closed = closedNow()
  find("chat-closed").hidden = !closed
  find("chat-contact-row").hidden = !closed || client.holder?.contact === true
  if (!closed) return
  const opens = client.opening?.opens_at
  const when = opens ? ` We open again on ${weekday(opens)}.` : ""
  setText(find("chat-closed-when"), `We are closed now.${when} You can leave a message.`)
  setText(find("chat-closed-message"), client.opening?.message ?? "")
}

// In the customer's own time zone, which may not be the company's.
function weekday(time: string): string {
  return new Date(time).toLocaleString([], {weekday: "long", hour: "2-digit", minute: "2-digit"})
}

function statusText(): string {
  if (client.refused) return "This chat is not available."
  if (!client.connected && everConnected) {
    return "Reconnecting. Unsent messages will go out when you are back."
  }
  if (!client.connected) return "Connecting"
  if (client.waiting) return "You are writing quickly. The rest will go out in a moment."
  return lasting ? holderText() : `${holderText()}. This chat will end when you close the page.`
}

function holderText(): string {
  switch (client.holder?.status) {
    case "queued": return closedNow() ? "Your message is saved" : "Waiting for the next free person"
    case "assigned": return `You are chatting with ${client.holder.name}`
    case "closed": return "This chat is closed. Write to open it again"
    default: return "Connected"
  }
}

function setText(element: HTMLElement, text: string): void {
  if (element.textContent !== text) element.textContent = text
}

form.addEventListener("submit", event => {
  event.preventDefault()
  const body = bodyField.value.trim()
  if (!body || client.refused) return
  client.send({id: crypto.randomUUID(), body, name: nameField.value.trim(), contact: contactField.value.trim()})
  bodyField.value = ""
  bodyField.focus()
  scroll.scrollTop = scroll.scrollHeight
})

bodyField.addEventListener("input", () => client.typing())
bodyField.addEventListener("keydown", event => {
  // While someone is composing, for example in Japanese, Enter picks a word.
  if (event.key !== "Enter" || event.shiftKey || event.isComposing) return
  event.preventDefault()
  form.requestSubmit()
})
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) client.catchUp()
})

// In a chat box, the page around us shows the button and the frame. These
// messages carry nothing private, so any page may receive them.
const framed = "framed" in page.dataset && window.parent !== window

function tellParent(type: "ready" | "close" | "replies", count = 0): void {
  if (framed) window.parent.postMessage({type: `wicketdesk:${type}`, count}, "*")
}

// The button on the page works out how many of these are new.
function tellAboutReplies(messages: readonly Message[]): void {
  tellParent("replies", messages.filter(({sender}) => sender === "staff").length)
}

if (framed) {
  find("chat-close").addEventListener("click", () => tellParent("close"))
  window.addEventListener("keydown", event => {
    if (event.key === "Escape" && !event.isComposing) tellParent("close")
  })
  window.addEventListener("message", event => {
    if (event.source !== window.parent || event.data?.type !== "wicketdesk:opened") return
    // A hidden frame has no height, so it could not scroll until now.
    scroll.scrollTop = scroll.scrollHeight
    bodyField.focus()
  })
}

show()
client.start()
tellParent("ready")
