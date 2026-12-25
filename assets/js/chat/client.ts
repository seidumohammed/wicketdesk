// Keeps a Conversation in step with the server.
//
// Messages go out one at a time, so they arrive in the order they were
// written. If an answer is lost, the same message is sent again with the same
// ID, and the server returns the copy it already has.

import type {Channel, Socket} from "phoenix"
import {Conversation, type Message, type Unsent} from "./conversation"

// Where unsent messages wait, so that reloading the page does not lose them.
export interface Outbox {
  load(): Unsent[]
  save(message: Unsent): void
  remove(id: string): void
}

interface Page {
  messages: Message[]
  more: boolean
}

// Who has the chat. The version goes up each time it moves.
export interface Holder {
  // When the chat began. Another time means that it is another chat.
  started: string
  version: number
  status: "queued" | "assigned" | "closed"
  name: string | null
  // Whether the company knows how to reach the customer elsewhere.
  contact: boolean
  // What the customer thought, once the chat is closed.
  rating: {good: boolean; comment: string | null} | null
}

export interface Opening {
  open: boolean
  opens_at: string | null
  message: string | null
}

interface Refusal {
  reason: string
  seconds?: number
}

interface Options {
  socket: Socket
  key: string
  token: string
  outbox: Outbox
  onChange: () => void
  timeoutMs?: number
}

// A longer wait than this is shown to the person, who can try again by hand.
const LONGEST_QUIET_WAIT_S = 60

const TYPING_EVERY_MS = 2000
const TYPING_SHOWN_MS = 4000

export class ChatClient {
  readonly conversation = new Conversation()
  connected = false
  refused = false
  // The server asked us to slow down. Messages wait and then go out.
  waiting = false
  typingName: string | null = null
  holder: Holder | null = null
  // Goes up when the chat was deleted, and everything on screen is old.
  chatsBefore = 0
  opening: Opening | null = null

  private readonly channel: Channel
  private readonly options: Options
  // Goes up with every connection. Answers from an older one must not touch
  // the state of the current one.
  private connection = 0
  private sending = false
  private catchingUp = false
  private typedAt = 0
  private typingTimer: ReturnType<typeof setTimeout> | undefined

  constructor(options: Options) {
    this.options = options
    options.outbox.load().forEach(message => this.conversation.add(message))

    // A function, so every rejoin asks for what is missing at that moment.
    this.channel = options.socket.channel("chat", () => ({
      key: options.key,
      token: options.token,
      after: this.conversation.lastSeq,
    }))
    this.channel.on("message", (message: Message) => {
      if (message.sender === "staff") this.showTyping(null)
      this.receive([message])
    })
    this.channel.on("typing", ({name}: {name: string}) => this.showTyping(name))
    this.channel.on("holder", (holder: Holder) => {
      this.setHolder(holder)
      this.options.onChange()
    })
    this.channel.on("deleted", () => {
      this.startAgain()
      this.options.onChange()
      this.catchUp()
    })
    this.channel.on("gone", () => this.refuse())
    this.channel.on("opening", (opening: Opening) => {
      this.opening = opening
      this.options.onChange()
    })
    this.channel.onError(() => this.disconnected())
    this.channel.onClose(() => this.disconnected())
  }

  start(): void {
    this.options.socket.connect()
    // Phoenix calls this again after every successful rejoin.
    this.channel
      .join(this.options.timeoutMs)
      .receive("ok", (page: Page & {holder: Holder | null; opening: Opening}) => {
        this.forgetConnection()
        this.connected = true
        this.opening = page.opening
        // The chat may have been deleted while we were away. Then these
        // messages, which start after the last one we had, are not enough.
        const another = this.holder && this.holder.started !== page.holder?.started
        if (another) this.startAgain()
        this.setHolder(page.holder)
        this.receive(another ? [] : page.messages)
        if (another || page.more) this.catchUp()
        this.sendNext()
      })
      .receive("error", ({reason}: {reason: string}) => {
        // Only these two are final. Anything else, such as a server that is
        // restarting, may pass, and Phoenix tries again by itself.
        if (reason !== "not_found" && reason !== "bad_request") return
        this.refuse()
      })
  }

  // News can arrive before the answer to joining, which is then older.
  private setHolder(holder: Holder | null): void {
    if (holder && holder.version >= (this.holder?.version ?? 0)) this.holder = holder
  }

  private startAgain(): void {
    this.chatsBefore += 1
    this.holder = null
    this.conversation.clear()
  }

  private refuse(): void {
    this.refused = true
    this.channel.leave()
    this.options.onChange()
  }

  send(message: Unsent): void {
    this.options.outbox.save(message)
    this.conversation.add(message)
    this.options.onChange()
    this.sendNext()
  }

  retry(id: string): void {
    this.conversation.mark(id, "sending")
    this.options.onChange()
    this.sendNext()
  }

  typing(): void {
    const now = Date.now()
    if (!this.connected || !this.conversation.lastSeq) return
    if (now - this.typedAt < TYPING_EVERY_MS) return
    this.typedAt = now
    this.channel.push("typing", {})
  }

  // Says how the closed chat went. The answer is whether it was saved.
  rate(good: boolean, comment: string): Promise<boolean> {
    return new Promise(resolve => {
      if (!this.connected || this.holder?.status !== "closed") return resolve(false)
      this.channel
        .push("rate", {version: this.holder.version, good, comment}, this.options.timeoutMs)
        .receive("ok", () => resolve(true))
        .receive("error", () => resolve(false))
        .receive("timeout", () => resolve(false))
    })
  }

  catchUp(): void {
    if (!this.connected || this.catchingUp) return
    this.catchingUp = true
    const connection = this.connection
    const finish = (again: boolean) => {
      if (connection !== this.connection) return
      this.catchingUp = false
      if (again) this.catchUp()
    }
    this.channel
      .push("catch_up", {after: this.conversation.lastSeq}, this.options.timeoutMs)
      .receive("ok", (page: Page) => {
        this.conversation.receive(page.messages)
        this.options.onChange()
        finish(page.more)
      })
      .receive("error", ({seconds = 5}: Refusal) => {
        setTimeout(() => finish(true), seconds * 1000)
      })
      .receive("timeout", () => finish(true))
  }

  private sendNext(): void {
    const next = this.conversation.nextToSend()
    if (!next || !this.connected || this.sending) return
    this.sending = true
    const connection = this.connection
    const finish = () => {
      if (connection === this.connection) this.sending = false
      this.options.onChange()
      this.sendNext()
    }
    const {id, body, name, contact} = next
    this.channel
      .push("send", {id, body, name, contact}, this.options.timeoutMs)
      .receive("ok", ({message}: {message: Message}) => {
        this.options.outbox.remove(id)
        this.conversation.mark(id, "saved")
        this.receive([message])
        finish()
      })
      .receive("error", ({reason, seconds = 0}: Refusal) => {
        if (reason === "too_many" && seconds <= LONGEST_QUIET_WAIT_S) {
          this.waiting = true
          this.options.onChange()
          setTimeout(() => {
            this.waiting = false
            finish()
          }, seconds * 1000)
          return
        }
        this.conversation.mark(id, "failed")
        finish()
      })
      .receive("timeout", finish)
  }

  private receive(messages: Message[]): void {
    const missing = this.conversation.receive(messages)
    // Another tab may have sent one of ours.
    messages.forEach(({id}) => id && this.options.outbox.remove(id))
    this.options.onChange()
    if (missing) this.catchUp()
  }

  private disconnected(): void {
    this.forgetConnection()
    this.showTyping(null)
  }

  private forgetConnection(): void {
    this.connection += 1
    this.connected = false
    this.sending = false
    this.catchingUp = false
  }

  private showTyping(name: string | null): void {
    clearTimeout(this.typingTimer)
    this.typingName = name
    if (name) this.typingTimer = setTimeout(() => this.showTyping(null), TYPING_SHOWN_MS)
    this.options.onChange()
  }
}
