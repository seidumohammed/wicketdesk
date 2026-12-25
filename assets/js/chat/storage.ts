// The customer's private token and unsent messages, kept in their browser.
//
// Some browsers block storage. The chat still works then, but it ends when the
// page is closed.

import type {Outbox} from "./client"
import type {Unsent} from "./conversation"

function openStorage(): Storage | null {
  try {
    localStorage.setItem("wicketdesk:test", "1")
    localStorage.removeItem("wicketdesk:test")
    return localStorage
  } catch {
    return null
  }
}

function newToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32))
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replaceAll("=", "")
}

export function openChatStorage(key: string) {
  const storage = openStorage()
  const tokenName = `wicketdesk:${key}:token`
  const token = storage?.getItem(tokenName) ?? newToken()
  storage?.setItem(tokenName, token)

  // Each message has its own entry, so two tabs cannot overwrite each other.
  const prefix = `wicketdesk:${key}:unsent:`
  const outbox: Outbox = {
    load() {
      const saved: (Unsent & {at: number})[] = []
      for (let i = 0; i < (storage?.length ?? 0); i++) {
        const name = storage!.key(i)!
        if (name.startsWith(prefix)) saved.push(JSON.parse(storage!.getItem(name)!))
      }
      return saved.sort((a, b) => a.at - b.at).map(({id, body, name, contact}) => ({id, body, name, contact}))
    },
    save(message) {
      try {
        storage?.setItem(prefix + message.id, JSON.stringify({...message, at: Date.now()}))
      } catch {
        // Storage is full. The message still goes out from memory.
      }
    },
    remove(id) {
      storage?.removeItem(prefix + id)
    },
  }

  return {token, outbox, lasting: storage !== null}
}
