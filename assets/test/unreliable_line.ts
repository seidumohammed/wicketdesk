// Runs the real chat client over a connection that keeps failing.
//
//     node unreliable_line.js ws://host:port/customer CHAT_KEY OWN STAFF
//
// Two tabs of one customer each send OWN messages while staff send STAFF
// replies. Connections are cut at random, and some live updates are thrown
// away. The result is printed as JSON for the Elixir test to compare with the
// database. See test/wicketdesk_web/unreliable_line_test.exs.

import {Socket} from "phoenix"
import {ChatClient, type Outbox} from "../js/chat/client"

declare const process: {argv: string[]; exit(code: number): never}

const [url = "", key = "", own = "0", staff = "0"] = process.argv.slice(2)
const ownCount = Number(own)
const expected = ownCount * 2 + Number(staff)
const DEADLINE = Date.now() + 45_000

let unreliable = true
let cuts = 0
let dropped = 0

class UnreliableSocket extends WebSocket {
  static open = new Set<UnreliableSocket>()

  constructor(address: string | URL, protocols?: string | string[]) {
    super(address, protocols)
    UnreliableSocket.open.add(this)
    this.addEventListener("close", () => UnreliableSocket.open.delete(this))
  }

  override set onmessage(handler: ((event: MessageEvent) => void) | null) {
    super.onmessage = handler && (event => {
      const [, , , name] = JSON.parse(event.data)
      if (unreliable && name === "message" && Math.random() < 0.1) {
        dropped += 1
        return
      }
      handler(event)
    })
  }

  // Whatever is on its way in either direction is lost, answers included.
  // Only open connections are cut. Node never reports the end of one that was
  // closed while still opening, which no browser does.
  cut(): void {
    if (this.readyState !== WebSocket.OPEN) return
    super.onmessage = null
    this.close()
    cuts += 1
  }
}

const noStorage: Outbox = {load: () => [], save() {}, remove() {}}
const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))))
  .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")
const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms))

const tabs = ["a", "b"].map(tab => {
  const socket = new Socket(url, {
    transport: UnreliableSocket as never,
    reconnectAfterMs: () => 20,
    rejoinAfterMs: () => 20,
  })
  const client = new ChatClient({
    socket, key, token, outbox: noStorage, onChange() {}, timeoutMs: 1000,
  })
  client.start()
  return {tab, client, sent: [] as string[]}
})

const cutting = (async () => {
  while (unreliable) {
    await sleep(40 + Math.random() * 160)
    for (const socket of UnreliableSocket.open) if (Math.random() < 0.5) socket.cut()
  }
})()

await Promise.all(tabs.map(async ({tab, client, sent}) => {
  for (let i = 1; i <= ownCount; i++) {
    const body = `${tab}${i}`
    sent.push(body)
    client.send({id: crypto.randomUUID(), body, name: "Rae"})
    await sleep(Math.random() * 60)
  }
}))

const settled = () => tabs.every(({client: {conversation}}) =>
  conversation.pending.length === 0 && conversation.lastSeq === expected)

while (!settled() && Date.now() < DEADLINE) {
  await sleep(100)
  // Once everything is saved, the line recovers. The last cut makes both tabs
  // reconnect and ask for anything they missed.
  if (unreliable && tabs.every(({client}) => client.conversation.pending.length === 0)) {
    unreliable = false
    await cutting
    for (const socket of UnreliableSocket.open) socket.cut()
  }
}

console.log(JSON.stringify({
  settled: settled(),
  cuts,
  dropped,
  tabs: tabs.map(({client}) => ({
    connected: client.connected,
    refused: client.refused,
    last: client.conversation.lastSeq,
    unsent: client.conversation.pending.length,
  })),
  sent: tabs.flatMap(({sent}) => sent),
  screens: tabs.map(({client}) =>
    client.conversation.messages.map(({seq, body}) => [seq, body])),
}))
process.exit(0)
