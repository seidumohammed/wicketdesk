// What one customer's screen knows about their chat. No network and no page
// code here, so the rules can be tested on their own.

export interface Message {
  seq: number
  sender: "customer" | "staff"
  body: string
  sent_at: string
  // The ID this customer's browser gave the message. Staff messages have none.
  id?: string
  // The first name of the person who answered. Customer messages have none.
  name?: string
}

export interface Unsent {
  id: string
  body: string
  name: string
  // How to reach them elsewhere. Asked for only while the company is closed.
  contact?: string
}

export interface Pending extends Unsent {
  // "saved" means the server has it, but earlier messages are still missing
  // here, so it cannot be put in its place yet.
  status: "sending" | "saved" | "failed"
}

export class Conversation {
  readonly messages: Message[] = []
  pending: Pending[] = []

  // Numbers have no gaps, so the last one is also how many we have.
  get lastSeq(): number {
    return this.messages.length
  }

  // Adds what comes next and ignores repeats. Returns true if something in
  // between is missing, so the caller can ask for it.
  receive(incoming: Message[]): boolean {
    for (const message of [...incoming].sort((a, b) => a.seq - b.seq)) {
      if (message.seq <= this.lastSeq) continue
      if (message.seq > this.lastSeq + 1) return true
      this.messages.push(message)
      this.pending = this.pending.filter(({id}) => id !== message.id)
    }
    return false
  }

  // The company deleted the chat. Messages that were never sent stay.
  clear(): void {
    this.messages.length = 0
    this.pending = this.pending.filter(({status}) => status !== "saved")
  }

  add(unsent: Unsent): void {
    this.pending.push({...unsent, status: "sending"})
  }

  mark(id: string, status: Pending["status"]): void {
    const message = this.pending.find(pending => pending.id === id)
    if (message) message.status = status
  }

  nextToSend(): Pending | undefined {
    return this.pending.find(({status}) => status === "sending")
  }
}
