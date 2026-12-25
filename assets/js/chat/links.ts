// Makes web addresses clickable. Only http and https count, and everything goes
// in as text, never as HTML. The rules are the same as in
// lib/wicketdesk_web/components/links.ex.

export function addLinked(element: HTMLElement, text: string): void {
  for (const part of text.split(/(https?:\/\/[^\s<>"]+)/i)) {
    // A full stop after an address ends the sentence, not the address.
    const address = part.replace(/[.,;:!?'")\]]+$/, "")
    if (!/^https?:\/\//i.test(part) || !URL.canParse(address)) {
      element.append(part)
      continue
    }
    const link = document.createElement("a")
    link.href = address
    link.textContent = address
    link.target = "_blank"
    link.rel = "noopener noreferrer nofollow"
    element.append(link, part.slice(address.length))
  }
}
