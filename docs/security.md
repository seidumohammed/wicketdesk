# Security check

Done on 25 December 2026 by the builder. It is not an independent test, and a company with sensitive chats should ask for one.

## Checked by tests that run with every change

- Every page of the app is on a list that says who may open it. A new page without an entry fails the test.
- A stranger is sent to sign in, and agents and managers are stopped where they should be.
- Another company's chats, staff and settings look the same as ones that do not exist.
- Every page sends strict browser rules: only the app's own scripts, no framing by other sites except the chat box.
- Every form goes to an address that exists.
- Limits on sign-ins, new companies, messages, password links and downloads.
- A password link works once, even when used twice at the same moment, and changing a password ends every session.
- Text from customers is never run as code, neither on a page nor in a spreadsheet.

## Checked by hand

| Check | Result |
|---|---|
| Known problems in the libraries (`mix hex.audit`, `npm audit`) | None. The first now runs with every change |
| Code scanner (Sobelow 0.20) | 7 warnings, each read and judged harmless. Two are files written only in development, two are report queries whose text is fixed, and three are protections that exist in a form the scanner does not see |
| Live version, run locally | The sign-in cookie is sent only over secure connections and cannot be read by scripts. Plain `http` is sent on to `https` |
| False visitor addresses | `scripts/check-address-header.mjs` says SAFE on a server without the setting, and NOT SAFE on one that believes a header visitors can fake |

## Found and fixed

- A hidden zero character in a sign-in, sign-up or search caused a server error. No data was exposed.
- Old sessions stayed in the database after they had ended. They are now removed at the next sign-in.
- A manager could start any number of downloads.

## Still open

- On the live site all visitors share the same limits until `CLIENT_ADDRESS_HEADER` is set and tested there. One person could use them up and stop others from signing in. See [go-live.md](go-live.md).
- Email addresses are not confirmed at sign-up.
- Creating a company reveals whether an email address already has an account.
- No second step at sign-in, such as a code from a phone.
- Anyone with access to the database can read the chats. They are not encrypted for the company alone.
- Nobody is told automatically when something looks wrong on the live site.
