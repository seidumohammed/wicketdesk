# Accessibility check

Checked on 25 December 2026 in the local app with axe-core 4.12.1, by keyboard, and at phone size (375 by 812).

## Automatic check

These pages were opened and checked at desktop size: the front page, sign-up, sign-in, both password pages, privacy, the customer's chat, inbox, an open chat, search, team, the three report pages, company, saved replies, company data and account.

| Found | Where | Now |
|---|---|---|
| The list of messages was not a list for a screen reader, because it was also marked as a live log | Customer's chat and open chat | Fixed. The log is now around the list |
| A label that browsers may ignore | The same place | Fixed with it |
| Two areas with the same name | Figures | Fixed |
| No main heading when a chat is open on a phone, because the list that holds it is hidden | Open chat, phone size | Open. The chat's own heading is there and gets the focus |
| The thin loading bar at the top is outside the page's areas | Staff pages | Left. It is decoration |

An automatic check finds only some problems.

## By keyboard, at phone size

- A customer reached the message box, wrote, and sent. Each step showed a clear outline.
- An agent opened that chat from the list. The focus moved to the chat's heading, then on to the reply box. The answer was sent.
- An agent deleted a chat. The page went back to the inbox and said so.

The customer's chat, inbox, open chat, figures, team, company, company data and privacy pages were also checked at phone size. None needed scrolling sideways.

## Not checked

- **No real screen reader was used.** Someone who knows NVDA or VoiceOver should go through one full chat before this is called accessible.
- The page that opens from an invitation.
- Other browsers, and real phones.
- Text at 200 percent size.
