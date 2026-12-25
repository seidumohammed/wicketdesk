# Wicketdesk

A live support desk, built with Elixir and Phoenix. A company adds a chat box to its website and answers customers from a shared inbox.

**Status:** stage 3 of 8 is built but not live yet. Customers and staff can chat, on a chat page or in a chat box on the company's own website. [PLAN.md](PLAN.md) lists every stage and the rules each one follows.

**Built with:** Elixir 1.20, Phoenix 1.8, LiveView 1.2, PostgreSQL 16, TypeScript, Tailwind CSS 4.

## What works today

**Chat**

- Each company has a chat page where customers write without an account
- Staff answer from a shared inbox that updates by itself, longest wait first
- Messages written offline are kept and sent when the connection returns
- Unsent text survives a page reload on both sides
- Typing signs, and a notice when a colleague is writing in the same chat
- Works on phones and by keyboard

**Chat box for other websites**

- One line of code adds it to a page
- It shows only on websites that an owner has approved
- The website's styles cannot change it, and it cannot read the page
- A count of new replies while it is closed, and it stays open from page to page
- Fills the screen on phones, closes with Escape

**Demo**

- One click gives a visitor a private copy: a made-up shop and its inbox, side by side
- No account and no email address. The copy is deleted after an hour, or at once with "End demo"

**Companies and staff**

- Create a company and become its first owner
- Owner, manager and agent roles
- Invite staff with a private link that works once, for 7 days
- Change roles, and turn accounts off or on
- Someone turned off loses access at once, even on a page they already have open
- The team page updates by itself when a colleague changes something
- Change your password, which signs out your other browsers

## Design decisions

| Decision | Reason |
|---|---|
| Each person belongs to one company | Every question about access has one answer |
| Every function takes a "scope" holding the person and their company | A company sent by the browser is never used |
| Another company's record gives the same answer as a missing one | Nobody can test which records exist |
| The database also refuses an invitation that mixes two companies | The rule holds even if the code is wrong |
| Staff changes lock the company's row, then check the person again | Two owners cannot remove each other at the same moment, and an old open page has no old rights |
| Accounts are turned off, not deleted | Past chats will need to show who answered |
| Only fingerprints of session and invitation tokens are stored | A leaked database does not give anyone a working link |
| Losing a role cancels invitations that person sent | Otherwise they keep a way to let people in |
| Invitation links are shown on screen, not emailed | The project sends no email, so there is no mail service to run |
| Passwords are hashed before a database transaction starts | Hashing is slow on purpose and would hold locks |

### Chat

| Decision | Reason |
|---|---|
| A message is saved first, then announced | Nobody sees a message that could still be lost |
| Messages in a chat are numbered 1, 2, 3 while the chat is locked | A jump in the numbers shows that something was missed, and the page asks for it |
| The browser gives each message an ID before sending | Sending again after a lost answer returns the first copy, not a second message |
| Pages listen for new messages before they read the old ones | The other order could miss one in between |
| A customer is known by a random token made in their browser | No account needed. The server keeps only a fingerprint |
| The browser never says which chat it wants | The server works it out from the token, so there is no chat ID to guess |
| Message text is kept out of the logs | Logs are read by more people than chats should be |

### Chat box, limits and demo

| Decision | Reason |
|---|---|
| The chat runs in a frame, and only the button is on the company's page | Neither side can read or restyle the other |
| The browser enforces the list of approved websites, from a header sent with the frame | A copied line of code does not work on another site |
| Website addresses are rebuilt from checked parts, never copied as typed | The list goes into a security header, where a stray `;` or `*` would change the rules |
| Only owners approve websites | It decides who can show the company's name |
| The frame uses no cookies | Browsers block cookies from other sites, and the chat does not need them |
| Limits are kept in memory | They are quick, and losing them on a restart does little harm. They would need a shared store with a second server |
| Wrong passwords are counted for an email and internet address together | A stranger cannot lock someone else out |
| New chats are counted by internet address | A new customer token costs nothing to make |
| A browser that is too fast is told how long to wait | The message stays on screen and goes out later |
| Only `http` and `https` addresses become links | Other kinds can run code |
| Demo copies have a time limit, a size limit and a maximum number | A public demo must not fill the database |
| An idle demo page disconnects | Otherwise one forgotten tab keeps a free server awake |

## Run it on Windows

You need Erlang 29, Elixir 1.20, PostgreSQL 16 and Node 22. Node is used for checking types and for one test. The settings expect PostgreSQL at `127.0.0.1:5441` with a role named `wicketdesk` that may create databases. The password in `config/dev.exs` is for local use only.

`scripts\dev` finds Elixir in `%USERPROFILE%\.elixir-install` and keeps build files in `%USERPROFILE%\.wicketdesk`, away from synced folders. If that folder is missing, it uses the Elixir on your path.

```
scripts\dev mix setup
scripts\dev mix phx.server
```

Open http://localhost:8070. The sample accounts are listed in `priv/repo/seeds.exs`, for example `esi@bramble.example` and `kofi@northlight.example`. Their shared password is at the top of that file.

To try both sides, sign in at `localhost:8070` and open the "your chat page" link from the inbox in another window.

To try the chat box on a separate website, run this in a second window and open http://localhost:8071:

```
python -m http.server 8071 --bind 127.0.0.1 --directory examples/shop
```

Then open http://127.0.0.1:8071. It is the same shop at an address that is not approved, so the browser blocks the chat.

## Checks

```
scripts\dev mix check
```

This checks formatting, compiles with warnings as errors, checks the TypeScript types, builds the page files and runs all tests. Tests use their own database, `wicketdesk_test`.

The two `*_race_test.exs` files use separate real database connections. Ordinary tests share one connection, which would hide a race.

`unreliable_line_test.exs` runs the real customer code in two tabs while connections are cut at random. It then checks that each message was saved once and that both tabs show the same 140 messages in order.

## Putting it online

Not done yet. [render.yaml](render.yaml) describes the server, [scripts/build.sh](scripts/build.sh) builds it, and [scripts/start.sh](scripts/start.sh) updates the database and starts it.

| Setting | Meaning |
|---|---|
| `DATABASE_URL` | Address of the database. Use a direct address, not a pooled one |
| `SECRET_KEY_BASE` | Protects sign-ins. Render makes one |
| `PHX_HOST` | Only for a domain of your own |
| `CLIENT_ADDRESS_HEADER` | The header that holds the visitor's address. See below |
| `OPEN_REGISTRATION` | `true` lets anyone create a company. Off by default, so the public demo collects no personal details |
| `DATABASE_SSL` | `false` only for a database on the same computer |

The production version was built and tried on Windows against an empty database. The two shell scripts' Linux start step and Render itself are not tried yet.

**Check on the first day online:**

1. Render may not offer these Erlang and Elixir versions. The first build shows it.
2. Without `CLIENT_ADDRESS_HEADER`, all visitors share the proxy's address and so share the limits. Find the header the host sets, send a false one with `curl`, and use it only if the false value is replaced.
3. If registration is opened, measure how long a password check takes on the small server.

## Known limits

- Chats cannot be closed or assigned yet. Any staff member can answer any chat. Both are planned for stage 4.
- Limits are for one server and start again when it restarts.
- The chat box needs a browser from 2023 or later.
- Customers need a browser that allows WebSockets.
- A customer who clears their browser data starts a new chat.
- The inbox shows the first 100 chats.
- There is no "forgot password" page, because no email is sent.
- Creating a company reveals whether an email address already has an account.

## Fonts

Schibsted Grotesk and Atkinson Hyperlegible Next, both under the SIL Open Font License. The licences are in `priv/static/fonts`.
