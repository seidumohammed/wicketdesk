// The customers and agents of the load test. See load/README.md.
//
// Customers run the real chat code. Agents open the real inbox page and speak
// to it the way LiveView's own browser code does. Everyone has their own
// connection and their own internet address, so the limits stay on.

import {readFileSync, existsSync, renameSync, writeFileSync} from "node:fs"
import {monitorEventLoopDelay} from "node:perf_hooks"
import {Socket, type Channel} from "phoenix"
import {ChatClient, type Outbox} from "../assets/js/chat/client"

const env = (name: string) => {
  const value = process.env[name]
  if (!value) throw new Error(`${name} is missing`)
  return value
}
const folder = env("LOAD_FOLDER")
const site = `http://localhost:${env("PORT")}`
const customerCount = Number(env("LOAD_CUSTOMERS"))
const each = Number(env("LOAD_MESSAGES"))
const seconds = Number(env("LOAD_SECONDS"))
const HEADER = env("CLIENT_ADDRESS_HEADER")

const sleep = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms))
const started = Date.now()
const say = (text: string) =>
  console.log(`${((Date.now() - started) / 1000).toFixed(1).padStart(6)} s  ${text}`)

async function until(what: string, done: () => boolean, limitMs: number): Promise<number> {
  const from = Date.now()
  while (!done()) {
    if (Date.now() - from > limitMs) throw new Error(`Gave up waiting: ${what}`)
    await sleep(25)
  }
  return Date.now() - from
}

const address = (kind: number, n: number) => `10.${kind}.${n >> 8}.${n & 255}`

// A WebSocket from one address, which can also carry a sign-in cookie.
function from(headers: Record<string, string>) {
  return class extends WebSocket {
    constructor(url: string | URL, protocols?: string | string[]) {
      // Node accepts headers here. Browsers do not.
      super(url, {protocols, headers} as never)
    }
  } as never
}

function summary(times: number[]) {
  const sorted = [...times].sort((a, b) => a - b)
  const at = (share: number) => sorted[Math.min(sorted.length - 1, Math.floor(share * sorted.length))]
  return {count: sorted.length, middle_ms: at(0.5), p95_ms: at(0.95), p99_ms: at(0.99), longest_ms: sorted.at(-1)}
}

const delay = monitorEventLoopDelay({resolution: 10})

// ---- Agents ----

interface Job {chat: number; ask: string; reply: string}

class Agent {
  private channel!: Channel
  private open = 0
  private seen = ""
  private readonly jobs: Job[] = []
  private working = false
  socket!: Socket
  lost = 0
  online = false
  static readonly answered: number[] = []

  constructor(readonly email: string, private readonly n: number) {}

  async signIn(password: string): Promise<void> {
    const headers: Record<string, string> = {[HEADER]: address(1, this.n)}
    const cookies = (response: Response) => {
      const [first] = response.headers.getSetCookie()
      if (first) headers.cookie = first.split(";")[0]!
    }
    const form = await fetch(`${site}/sign-in`, {headers})
    cookies(form)
    const token = (await form.text()).match(/name="_csrf_token"[^>]*value="([^"]+)"/)![1]!
    const done = await fetch(`${site}/sign-in`, {
      method: "POST", headers, redirect: "manual",
      body: new URLSearchParams({_csrf_token: token, "user[email]": this.email, "user[password]": password}),
    })
    if (done.status !== 302) throw new Error(`Sign-in answered ${done.status}`)
    cookies(done)

    const page = await (await fetch(`${site}/inbox`, {headers})).text()
    const read = (pattern: RegExp) => page.match(pattern)![1]!
    const csrf = read(/name="csrf-token" content="([^"]+)"/)
    const id = read(/<div id="(phx-[^"]+)"/)
    const session = read(/data-phx-session="([^"]+)"/)
    const fixed = read(/data-phx-static="([^"]+)"/)

    this.socket = new Socket(`ws://localhost:${env("PORT")}/live`, {
      params: {_csrf_token: csrf}, transport: from(headers), heartbeatIntervalMs: 10_000,
    })
    this.socket.onClose(() => { this.lost += 1; this.online = false })
    this.socket.connect()
    this.channel = this.socket.channel(`lv:${id}`, () => ({
      url: `${site}/inbox`, params: {_csrf_token: csrf, _mounts: 0}, session, static: fixed,
    }))
    this.channel.on("diff", diff => this.look(diff))
    await new Promise<void>((resolve, reject) => {
      this.channel.join(30_000)
        .receive("ok", () => { this.online = true; resolve() })
        .receive("error", answer => reject(new Error(JSON.stringify(answer))))
        .receive("timeout", () => reject(new Error("The inbox did not open in time")))
    })
  }

  // Keeps only what may hold the message that the agent is waiting for.
  private look(diff: unknown): void {
    this.seen = (this.seen + JSON.stringify(diff)).slice(-40_000)
  }

  private push(event: string, payload: object): Promise<void> {
    return new Promise((resolve, reject) => {
      this.channel.push(event, payload, 60_000)
        .receive("ok", ({diff}) => { if (diff) this.look(diff); resolve() })
        .receive("error", () => reject(new Error(`${event} was refused`)))
        .receive("timeout", () => reject(new Error(`${event} got no answer`)))
    })
  }

  add(job: Job): void {
    this.jobs.push(job)
    if (!this.working) void this.work()
  }

  // One chat at a time, like a person: open it, read the message, answer.
  private async work(): Promise<void> {
    this.working = true
    for (let job = this.jobs.shift(); job; job = this.jobs.shift()) {
      if (this.open !== job.chat) {
        this.seen = ""
        this.open = job.chat
        await this.push("live_patch", {url: `${site}/inbox/${job.chat}`})
      }
      await until(`${job.ask} on the agent's screen`, () => this.seen.includes(job.ask), 60_000)
      const from = Date.now()
      const value = new URLSearchParams({"reply[client_id]": crypto.randomUUID(), "reply[body]": job.reply})
      await this.push("event", {type: "form", event: "send_reply", value: value.toString()})
      Agent.answered.push(Date.now() - from)
    }
    this.working = false
  }
}

// ---- Customers ----

const noStorage: Outbox = {load: () => [], save() {}, remove() {}}
const sent: string[] = []
const saveTimes: number[] = []
const replyTimes: number[] = []
const replySentAt = new Map<string, number>()

class Customer {
  readonly name: string
  readonly socket: Socket
  readonly client: ChatClient
  private readonly sentAt = new Map<string, number>()
  private read = 0
  replies = 0

  constructor(n: number, key: string) {
    this.name = `C${n}`
    this.socket = new Socket(`ws://localhost:${env("PORT")}/customer`, {
      transport: from({[HEADER]: address(2, n)}),
    })
    const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))))
      .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")
    this.client = new ChatClient({
      socket: this.socket, key, token, outbox: noStorage, onChange: () => this.changed(),
    })
  }

  send(body: string): void {
    const id = crypto.randomUUID()
    this.sentAt.set(id, Date.now())
    sent.push(body)
    this.client.send({id, body, name: this.name})
  }

  private changed(): void {
    const {messages} = this.client.conversation
    for (; this.read < messages.length; this.read++) {
      const {id, sender, body} = messages[this.read]!
      if (sender === "staff") {
        this.replies += 1
        replyTimes.push(Date.now() - replySentAt.get(body)!)
      } else saveTimes.push(Date.now() - this.sentAt.get(id!)!)
    }
  }
}

// ---- The test ----

await until("the server", () => existsSync(`${folder}/setup.json`), 60_000)
const setup = JSON.parse(readFileSync(`${folder}/setup.json`, "utf8")) as
  {key: string; password: string; emails: string[]}

const agents = setup.emails.map((email, i) => new Agent(email, i + 1))
const waiting = [...agents]
await Promise.all([1, 2, 3, 4].map(async () => {
  for (let agent = waiting.pop(); agent; agent = waiting.pop()) await agent.signIn(setup.password)
}))
say(`${agents.length} agents have their inbox open`)

const customers = Array.from({length: customerCount}, (_, i) => new Customer(i + 1, setup.key))
const connected = () => customers.filter(({client}) => client.connected).length
const connectFrom = Date.now()
for (const [i, customer] of customers.entries()) {
  customer.client.start()
  if (i % 20 === 19) await sleep(100)
}
await until("everyone to connect", () => connected() === customerCount, 60_000)
const connect_ms = Date.now() - connectFrom
say(`${customerCount} customers are connected`)

// Everyone writes at once, which is the worst moment for the queue.
delay.enable()
const assignFrom = Date.now()
for (const customer of customers) customer.send(`${customer.name} hello`)
await until("every chat to have an agent", () => existsSync(`${folder}/chats.json`), 180_000)
const all_assigned_ms = Date.now() - assignFrom
const first_messages = summary(saveTimes.splice(0))
say(`every customer has an agent, after ${all_assigned_ms} ms`)

const chats = JSON.parse(readFileSync(`${folder}/chats.json`, "utf8")) as
  {id: number; customer: string; agent: string}[]
const agentFor = new Map(agents.map(agent => [agent.email, agent]))
const chatOf = new Map(chats.map(chat => [chat.customer, chat]))

const talkFrom = Date.now()
const talking = customers.map(async customer => {
  const chat = chatOf.get(customer.name)!
  const pause = seconds * 1000 / each
  await sleep(Math.random() * pause)
  for (let i = 1; i <= each; i++) {
    const ask = `${customer.name} question ${i} end`
    const reply = `${customer.name} answer ${i} end`
    customer.send(ask)
    agentFor.get(chat.agent)!.add({
      chat: chat.id, ask,
      get reply() {
        sent.push(reply)
        replySentAt.set(reply, Date.now())
        return reply
      },
    })
    await sleep(pause * (0.5 + Math.random()))
  }
})

// Half way through, every customer loses the connection at the same moment.
await sleep(seconds * 500)
for (const {socket} of customers) (socket as never as {conn: WebSocket}).conn.close()
const cutAt = Date.now()
// The close takes a moment to be noticed. Without this, nobody looks away.
await until("the cut to be noticed", () => connected() < customerCount, 10_000)
await until("everyone to be back", () => connected() === customerCount, 60_000)
const back_after_cut_ms = Date.now() - cutAt
say(`all connections were cut, and everyone was back after ${back_after_cut_ms} ms`)

await Promise.all(talking)
say("the last question is sent")
let settled = true
try {
  await until("the last answers", () => customers.every(({client, replies}) =>
    replies === each && client.conversation.pending.length === 0), 60_000)
} catch { settled = false }
const talk_ms = Date.now() - talkFrom
delay.disable()
say(settled ? "every customer has every answer" : "some answers never came")

const total = customerCount * each * 2
writeFileSync(`${folder}/result.tmp`, JSON.stringify({
  customers: customerCount,
  agents: agents.length,
  settled,
  messages_each_second: Math.round(total / (talk_ms / 1000)),
  connect_ms, all_assigned_ms, back_after_cut_ms,
  first_messages,
  customer_message_saved: summary(saveTimes),
  agent_reply_saved: summary(Agent.answered),
  agent_reply_on_customers_screen: summary(replyTimes),
  agents_disconnected: agents.reduce((sum, {lost}) => sum + lost, 0),
  // High values would mean that this program was too slow, not the server.
  test_program_delay_p99_ms: Math.round(delay.percentile(99) / 1e6),
  sent,
  screens: Object.fromEntries(customers.map(({name, client}) =>
    [name, client.conversation.messages.map(({seq, body}) => [seq, body])])),
}))
renameSync(`${folder}/result.tmp`, `${folder}/result.json`)
process.exit(0)
