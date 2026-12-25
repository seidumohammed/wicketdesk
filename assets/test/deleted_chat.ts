// The real chat client, when the company deletes the chat.
//
//     node deleted_chat.mjs ws://host:port/customer CHAT_KEY
//
// Prints one line of JSON for each step and waits for a line on standard
// input before the next. See test/wicketdesk_web/deleted_chat_test.exs.

import {Socket} from "phoenix"
import {ChatClient, type Outbox} from "../js/chat/client"

declare const process: {
  argv: string[]
  exit(code: number): never
  stdin: {once(event: "data", then: () => void): void}
}

const [url = "", key = ""] = process.argv.slice(2)
const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))))
  .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")
const noStorage: Outbox = {load: () => [], save() {}, remove() {}}

const socket = new Socket(url, {reconnectAfterMs: () => 20, rejoinAfterMs: () => 20})
const client = new ChatClient({socket, key, token, outbox: noStorage, onChange() {}})

const nextLine = () => new Promise<void>(resolve => process.stdin.once("data", resolve))
const say = (body: string) => client.send({id: crypto.randomUUID(), body, name: "Rae"})

// The screen, once nothing on it is unsent and it has this many messages.
async function report(count: number): Promise<void> {
  const end = Date.now() + 10_000
  const {conversation} = client
  while (Date.now() < end) {
    await new Promise(resolve => setTimeout(resolve, 20))
    if (client.connected && !conversation.pending.length && conversation.lastSeq === count) break
  }
  console.log(JSON.stringify({
    refused: client.refused,
    unsent: conversation.pending.length,
    screen: conversation.messages.map(({seq, body}) => [seq, body]),
  }))
}

client.start()
say("one")
say("two")
say("three")
await report(3)

// Deleted while the customer is looking at it.
await nextLine()
await report(0)
say("four")
say("five")
await report(2)

// Deleted while the customer is offline and writing.
await new Promise<void>(resolve => socket.disconnect(resolve))
say("six")
console.log("{}")
await nextLine()
socket.connect()
await report(1)

// The whole company is deleted.
await nextLine()
while (!client.refused) await new Promise(resolve => setTimeout(resolve, 20))
console.log(JSON.stringify({refused: true}))
process.exit(0)
