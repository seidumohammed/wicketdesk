# Wicketdesk

A live support desk, built with Elixir and Phoenix. A company adds a chat box to its website and answers customers from a shared inbox.

**Status:** all 8 stages are built. Any company can sign up, chat with customers on a chat page or in a chat box on its own website, and share the chats out among its staff. Staff have private notes, saved replies, tags, search and opening hours. Managers see the team live, with reports and customer ratings. [The case study](docs/case-study.md) tells how it was built and what went wrong. [PLAN.md](PLAN.md) lists every stage and the rules each one follows.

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

**Sharing out the work**

- A new customer goes to someone who is online and has room, starting with whoever has the fewest chats
- When everyone is full, customers wait in a queue that shows how long each has waited
- Staff can take a chat by hand, from the queue or from a colleague
- Only the person who has a chat can reply. If they lose it while typing, their text stays on screen
- Each person can stop new chats, and the company sets how many one person may have
- Customers see who they are chatting with, or that they are waiting
- A closed chat opens again when the customer writes

**When someone disappears**

- Their chats are kept for 30 seconds, with the time left shown to colleagues
- If they come back in time, nothing moves
- If not, each chat goes back to its old place in the queue and on to a free colleague, once
- A crash or a restart in the middle does not lose the deadline. After a restart, everyone gets a new 30 seconds
- A browser tab in the background still counts as online
- Unsent text is still there when the person comes back, even if a colleague has the chat

**Daily tools**

- Private notes between the messages, which customers never receive
- Saved replies that fill in the customer's name and can be changed before sending
- Pass a chat to a colleague who is online and has room, with a note for them
- Up to 8 tags on a chat, with suggestions from tags already in use
- Search by words in messages and notes, by name, contact or tag
- The history of each chat: who had it, when, and why it moved
- Opening hours in the company's own time zone. While closed, customers see when it opens and can leave a message with an email or phone number
- Chats that come in while closed wait in the queue and are given out at the next opening

**For managers**

- A live page with the queue, the longest waits, who is online and how many chats each person has
- Figures for any period up to a year: customers, first replies, time in the queue and ratings, by day or week and for each person
- Customers can rate a closed chat as good or not good, with a comment
- A log of what staff did: moves of chats, and changes to staff, settings, websites and saved replies
- A CSV download, without message text or contact details
- Agents cannot open any of these

**Companies and staff**

- Create a company and become its first owner
- Owner, manager and agent roles
- Invite staff with a private link that works once, for 7 days
- Change roles, and turn accounts off or on
- Someone turned off loses access at once, even on a page they already have open
- The team page updates by itself when a colleague changes something
- Change your password, which signs out your other browsers
- Choose a new password with a link sent by email, once an email service is set up

**Privacy**

- A page that says what is stored, where and for how long
- An owner can download everything the company has stored, or delete it
- Owners and managers can delete one customer's chat

## Measured

| What | Result |
|---|---|
| [Load](docs/load-test.md) | 1,000 customers and 50 agents on one laptop, 9,000 messages, none lost or repeated |
| [Accessibility](docs/accessibility.md) | Automatic and keyboard checks, and what was not checked |
| [Security](docs/security.md) | What was checked, what was fixed and what is still open |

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
| Invitation links are shown on screen, not emailed | Inviting people works without an email service |
| A password link is used up by deleting it | Of two uses at the same moment, only one can delete it |
| "Forgot your password?" gives the same answer for every address | The page does not reveal who has an account |
| A new password ends every session and the person gets an email | If a stranger did it, they lose access and the owner of the account knows |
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

### Chat box and limits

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

### Sharing out the work

| Decision | Reason |
|---|---|
| Every move locks the chat, then the person who gets it, always in that order | Two people who want one chat go one after the other, and two moves can never wait for each other |
| Each move raises the chat's version, and a request with an old version is refused | Someone acting on an old page cannot undo a newer move |
| The limit is counted while the person is locked | Two chats arriving together cannot both take the last place |
| One small process for each active company hands out its chats | It remembers nothing and reads the queue again after a crash, so no customer is lost |
| That process only suggests. The database rules check again | Two of them at once would still be safe |
| It acts when something happens and never checks on a timer | A quiet company costs nothing |
| Who is online comes from open pages and is never saved | It is a hint for choosing, not a permission |
| The database refuses a chat that is both waiting and held | The rule holds even if the code is wrong |
| A chat keeps its first place if it goes back to the queue | Nobody waits twice |

### Many people at once

| Decision | Reason |
|---|---|
| An open inbox shows the first change at once and collects those that follow for a quarter of a second | In a rush, each of 50 inboxes had to draw its lists again for each of 1,000 customers |
| The queue and the colleagues' list show 50 chats and count the rest | Nobody reads further, and long lists made every update slow |
| Requests to hand out chats that are waiting together get one answer | One look at the queue answers all of them |

### Privacy

| Decision | Reason |
|---|---|
| Deleting really deletes, with nothing kept behind | It is what the person asked for |
| Downloading or deleting a company's data asks for the password again | An unlocked computer is not enough |
| The download is sent in small parts | A large company does not fill the server's memory |
| The log says who deleted a chat, without the customer's name | The name should be gone too |

### Daily tools

| Decision | Reason |
|---|---|
| Private notes have their own table | The query for a customer's messages cannot return a note by mistake |
| Notes are announced only on the staff topic | The customer's connection never receives one, not even hidden |
| Replies and notes have separate boxes and drafts | Changing from one to the other cannot turn a note into a reply |
| Passing a chat on saves the note and the move together | A colleague never gets a chat without its note, or a note without its chat |
| There is no "back to the queue" button | The queue would give the chat straight back to whoever has room |
| Search uses PostgreSQL | It needs no second system, and the words are updated with each message |
| Search keeps words as written, without grammar rules | It works in any language. The start of a word is enough |
| Found words are marked in pieces of plain text, never as HTML | A message cannot add code to the page |
| Opening hours are stored as local times | Nine o'clock stays nine o'clock when the clocks change |
| The page sets one timer for the next opening or closing | Nothing checks the time again and again |
| Staff can still take chats while closed | Someone who works late is not stopped |

### For managers

| Decision | Reason |
|---|---|
| Everything is counted in visits, and a visit belongs to the day it started | The parts of a report always add up |
| Each move of a chat stores the number of the newest message | It says which messages belong to which visit, without comparing clocks |
| Whether the company was closed is stored when the customer writes | Changing the opening hours later does not change old figures |
| Times leave out customers who wrote while the company was closed | A message left at night would make a quick team look slow |
| "Usual" is the middle value, not the average | One very long wait does not hide the rest |
| PostgreSQL works out the figures from the messages and moves | There are no separate totals that could become wrong |
| Days are cut in the company's time zone | A day has 23 or 25 hours when the clocks change |
| The live page reads again when something happens, at most once a second | A quiet company costs nothing, and a busy one is not read all the time |
| A rating names the closing it is about | A page that is out of date cannot rate a later chat |
| A log entry is saved together with its change | Neither can exist without the other |
| CSV text that starts like a formula gets an apostrophe | A customer could otherwise put a formula in a manager's spreadsheet |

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

`security_test.exs` lists every page of the app with who may open it. A new page without an entry fails the test.

`deleted_chat_test.exs` deletes a chat while the real customer code has it open.

The `*_race_test.exs` files use separate real database connections. Ordinary tests share one connection, which would hide a race.

`reports_test.exs` makes up hundreds of past chats in three time zones, across changes of the clocks. It counts every figure a second time from the raw rows, without SQL, and compares the two.

`two_servers_test.exs` starts separate servers on one database, `wicketdesk_test_servers`, and stops them without warning. It checks that each chat moves once, and that a restart gives people time to come back.

`unreliable_line_test.exs` runs the real customer code in two tabs while connections are cut at random. It then checks that each message was saved once and that both tabs show the same 140 messages in order.

## Putting it online

Live at [wicketdesk.onrender.com](https://wicketdesk.onrender.com). The free server sleeps when nobody visits, so the first page can take about a minute. The setup steps are in [docs/go-live.md](docs/go-live.md). [render.yaml](render.yaml) describes the server, [scripts/build.sh](scripts/build.sh) builds it, and [scripts/start.sh](scripts/start.sh) updates the database and starts it.

| Setting | Meaning |
|---|---|
| `DATABASE_URL` | Address of the database. Use a direct address, not a pooled one |
| `SECRET_KEY_BASE` | Protects sign-ins. Render makes one |
| `PHX_HOST` | Only for a domain of your own |
| `CLIENT_ADDRESS_HEADER` | The header that holds the visitor's address. See below |
| `BREVO_API_KEY`, `EMAIL_FROM` | For the emails about forgotten passwords. Without both, the page says that it cannot send any |
| `CONTACT_EMAIL` | The address on the privacy page |
| `OPEN_REGISTRATION` | `false` stops new companies from signing up |
| `DATABASE_SSL` | `false` only for a database on the same computer |

The GitHub checks build and start this version on Linux with the same scripts.

## Known limits

- A closed page is noticed at once. A lost connection can take up to 35 seconds to notice, and the 30 seconds start after that.
- Limits are for one server and start again when it restarts. On the live site all visitors share them until `CLIENT_ADDRESS_HEADER` is set.
- The chat box needs a browser from 2023 or later.
- Customers need a browser that allows WebSockets.
- A customer who clears their browser data starts a new chat.
- The inbox starts with up to 100 chats, the queue first.
- Search shows the newest 50 chats that match.
- Opening hours have one opening and one closing time a day, and no list of holidays.
- A message left while closed is answered in the chat. Customers get no email about it, so staff use the customer's email or phone themselves.
- The figures are worked out each time a page opens. With 24,000 customers in 90 days, reading them took under two seconds on a laptop.
- Figures and the activity log cannot be limited to one manager's team. Everyone in the company is included.
- Changes to settings and staff are in the log from stage 7 onwards. Moves of chats go back to stage 4.
- Old chats are kept until someone deletes them. There is no automatic deletion.
- Email addresses are not confirmed when someone signs up.
- Creating a company reveals whether an email address already has an account.

## Fonts

Schibsted Grotesk and Atkinson Hyperlegible Next, both under the SIL Open Font License. The licences are in `priv/static/fonts`.
