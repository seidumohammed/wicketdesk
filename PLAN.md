# Wicketdesk: live support chat

Status: all 8 stages are built. How to run it is in the [README](README.md).

Wicketdesk lets a company add a chat box to its website and answer customers from a shared inbox. A chat goes to one available agent. If that agent disconnects, the chat is passed on once, with every message still there.

Several companies use the same system, and each sees only its own chats. The sample companies, people and messages are made up. The live version is open to real companies.

## Who uses it

| Person | What they need |
|---|---|
| Customer | Ask a question without an account, lose signal, come back and carry on |
| Agent | See their chats, reply quickly, know who is waiting, pass a chat to someone else |
| Manager | Set opening hours and staff, watch the queue, see waiting and reply times |
| Owner | Everything a manager can do, plus approved websites and staff roles |

## What it must prove

| Claim | Proof |
|---|---|
| No accepted message is lost or shown twice | A test that cuts connections at random, then compares both screens with the database |
| A chat never has two agents | A test where many agents try to take the same chat at the same moment |
| A chat is handed over once | Tests that disconnect an agent, crash the router and restart the server during a handover |
| Companies are separate | Tests that try to read, join and search another company's chats |
| It copes with load | A published load test, with the computer it ran on and any limits found |
| It works for everyone | A full chat by keyboard, with a screen reader and at phone size |

"Accepted" means the server saved the message and told the sender so. Until then, the sender's screen says "Sending".

## The hardest problem: handing over a live chat

An agent's internet drops while a customer is typing. The system must decide whether the agent has gone or is only reconnecting. Moving too early annoys everyone. Moving too late leaves the customer alone. Moving twice puts two agents in one chat.

### Rules for messages

1. A message is saved in PostgreSQL before it is shown as sent. Live updates go out only after the save.
2. Each chat numbers its messages 1, 2, 3. The number is given while that chat's row is locked, so the order is the same on every screen.
3. The sender's screen gives each message its own ID. Sending again after a lost answer returns the first message instead of saving a second.
4. Phoenix sends each live update at most once, so an update can be missed. Each screen remembers the last number it has seen and asks for anything after it when it reconnects or notices a gap.

### Rules for agents

5. A new chat goes to an online agent of the same company with room for it. The agent with the fewest open chats is chosen, then the one who has waited longest. The usual limit is 4 chats.
6. The database makes the final decision. Taking a chat locks the chat and the agent, then checks the state and the limit again.
7. Every assignment has a version number that goes up each time the chat moves. An action carrying an old number is refused, and the agent keeps the text they typed.
8. Closing one browser tab does not make an agent offline if another is open.

### Rules for handover

9. When an agent's last connection ends, a 30 second deadline is saved in the database. If they return in time, nothing moves. A closed page is noticed at once, a lost connection within 35 seconds.
10. After the deadline, the chat returns to the queue in its original place, ahead of newer chats. The move works only if the version number has not changed, so it cannot happen twice.
11. If nobody is free, the customer is told they are waiting. The chat is never given to an agent who is offline or full.
12. After a server restart, everyone looks offline for a moment. Agents get a fresh 30 seconds to reconnect before anything moves.

## Technology

| Part | Choice | Reason |
|---|---|---|
| Language and framework | Elixir 1.20, Phoenix 1.8 | Every connection runs as its own small process, so one failure does not stop the others |
| Agent inbox | Phoenix LiveView | Live pages without a separate frontend project |
| Chat box | TypeScript with Phoenix Channels | It must be small and run on other people's websites |
| Database | PostgreSQL 16 | Row locks, database rules and built-in search |
| Who is online | Phoenix Presence | Tracks several tabs for one person. It is treated as a hint, never as the final answer |
| Timers | Supervised processes, with deadlines saved in PostgreSQL | A restarted process can pick up where the old one stopped |
| Sign-in | Started from Phoenix's own generator, then cut down | The generator relies on email links, and this project sent no email at first. Passwords use Erlang's built-in PBKDF2, because the suggested library took about 4 seconds for each one |
| Hosting | Render and Neon free plans | Render supports Elixir directly, and other projects here plan to use both |

Exact versions are fixed when stage 1 starts. The versions above were current on 24 December 2026.

### Which processes we create

- **One router for each active company.** It decides which agent gets the next chat and watches the handover deadlines. If it crashes, its supervisor restarts it and it reads the current state from the database.
- **No process for each chat.** A chat's state is already in the database, so a second copy in memory could only disagree with it.

The router makes decisions tidy. The database rules make them safe, even if two routers for one company ever run together.

### Why not a job library

Oban is the usual choice for background jobs in Elixir. It checks the database regularly, which would stop the free database from sleeping and use up its monthly allowance. Our timers are few and simple, so we run them ourselves and explain the trade-off in the case study.

## The chat box on other websites

- One line of code loads a small script, which opens the chat in a separate frame. The company's page and the chat cannot read each other's contents.
- Each company lists its approved websites, and browsers refuse to show the chat box anywhere else. This stops casual copying. It is **not** a security lock, because a program that is not a browser can ignore it.
- Real protection comes from rate limits, message size limits and a private random token for each customer. Only a fingerprint of the token is saved.
- Some browsers clear or block storage in frames. If that happens, the customer starts a new chat and is told so. They are never shown someone else's.
- Messages are shown as plain text. Links are made clickable only if they start with `http` or `https`.

## Stages

Each stage ends with passing tests, a browser check at desktop and phone size, and interview notes.

| Stage | What gets built | It works when | Main skill shown |
|---|---|---|---|
| 1. Foundations | Sign-in, companies, staff roles, sample data, one command for all checks | Two companies can sign in and neither can see the other | Phoenix basics, data separation |
| 2. A chat that keeps its messages | Customer page and agent inbox, message numbers, reconnecting, typing signs | Both sides chat, lose connection and lose nothing | Channels, LiveView, message ordering |
| 3. Chat box and go live | Chat box for other sites, approved websites, limits, first live version | A separate made-up shop page can chat with the inbox | Embedding safely, deployment |
| 4. Sharing out the work | Who is online, chat limits, queue, automatic assignment, taking a chat by hand | Many agents compete for one chat and one wins | Presence, supervised processes, locking |
| 5. Handover and recovery | 30 second deadline, handover, crash and restart recovery, a test with two servers | An agent disappears and the chat moves once | Failure handling |
| 6. Daily tools | Private notes, saved replies, passing a chat on, tags, search, opening hours, leaving a message when closed | An agent can finish a normal day's work | Product design, PostgreSQL search |
| 7. Manager area | Live queue view, waiting and reply times, customer ratings, staff activity log, CSV download | The figures match a separate check against the raw messages | Reporting in SQL, permissions |
| 8. Proof and finish | Load test, accessibility check, security check, what real companies still need, case study | The results are published, including what failed | Running a finished product |

The project goes live after stage 3, so there is something to show early.

**Load test target:** 1,000 connected customers and 50 agents, with no lost or repeated messages. This was the goal, and [the test reached it](docs/load-test.md) after two problems in the inbox were fixed. The free server is too small for this test, so it ran on a laptop.

## Rules that hold in every stage

- Every database query for company data goes through that company's scope. Joining a live channel is checked in the same way as opening a page.
- The server decides who sent a message. A name or role sent by the browser is ignored.
- Typing signs and online dots are never saved, and nothing important depends on them.
- Live updates go out only after the database save has finished.
- Private notes never travel to the customer's browser, not even hidden.
- Messages cannot be edited or deleted by agents. Every assignment and handover is kept in a history.
- Times are stored in UTC and shown in the company's time zone.
- Message text and customer tokens never appear in logs.
- Elixir code is formatted with `mix format`, and compiler warnings count as errors.

## Real companies

Stage 3 had a private demo for each visitor. It was removed in stage 4, because the project is now a product that companies sign up for.

Built in stage 8: a way back in after a forgotten password, downloading and deleting a company's data, deleting one customer's chat, and a privacy page.

Still needed before asking companies to depend on it:

- An email service, set up in Render, for forgotten passwords
- Separate limits for each visitor on the live site. The setting and a test for it exist, but someone must try it there
- A paid server that does not sleep, and a database plan with longer backups than 6 hours
- A lawyer's look at the privacy page, and terms of use
- Confirming email addresses at sign-up
- Automatic deletion of old chats
- Someone who is told when the live site fails

**Limits of free hosting**

- The server sleeps after 15 minutes without traffic and takes about a minute to wake.
- An open chat keeps the server awake, because the browser regularly signals that it is still there. Render's 750 free hours a month are shared by all services in the account. An inbox left open all day therefore uses them up faster.
- Render may restart a free server at any time. The recovery rules above must cope with that.
- The free plan runs one server only, so the two-server test is done locally.
- The free database sleeps after 5 minutes. When nobody is using the app, nothing may keep checking it.

## Design

**Idea:** a wicket is a small service window. The inbox should feel like a calm counter: who is waiting, who is being served, and what to do next.

**The memorable part:** the queue rail. Each waiting customer is a small ticket showing their name and waiting time. During a handover, the ticket visibly moves from one agent to the next. People who turn motion off see the same change as text.

| Use | Colour | Contrast |
|---|---|---|
| Text | Ink `#17262B` on white | 15.6 to 1 |
| Text on page background | Ink on mist `#F3F6F5` | 14.3 to 1 |
| Quiet text | Slate `#53656B` on white | 6.1 to 1 |
| Quiet text on page background | Slate on mist | 5.6 to 1 |
| Buttons and links | Pine `#0B6B5D` on white | 6.4 to 1 |
| Customer's message | Ink on `#E3ECEA` | 12.9 to 1 |
| Waiting too long | Ink on coral `#FF9B7A` | 7.6 to 1 |
| Private note | Ink on cream `#FFF1C9` | 13.9 to 1 |
| Away | Brown `#8A5300` on white | 6.3 to 1 |
| Errors | Red `#B3261E` on white | 6.5 to 1 |
| Outlines of boxes and buttons | `#7A8B90` on white | 3.6 to 1 |

All text passes the 4.5 to 1 accessibility minimum, and outlines pass the 3 to 1 minimum. Meaning is never shown by colour alone. Private notes also carry the words "Only your team can see this".

**Type:** Schibsted Grotesk for headings and Atkinson Hyperlegible Next for messages, because agents read all day. Both are served from our own site.

**Agent inbox**

```
+-----------------------------------------------------------------+
| Wicketdesk    Inbox  Search  Reports          You: Online  [v]  |
+-----------------------------------------------------------------+
| WAITING  [ Ama 0:42 ] [ Leo 1:15 ] [ Mina 3:08 ! ]              |
+----------------+-------------------------------+----------------+
| Your chats 3/4 |  Tomas                        | About Tomas    |
|                |                               |                |
| > Tomas        |  Is my order on its way?      | Page: Delivery |
|   Priya     2  |          Let me check that.   | Tags: delivery |
|   Kofi         |  Thanks!                      |                |
|                |  Tomas is typing              | History        |
|                |-------------------------------| Joined queue   |
|                | [ Reply | Private note ]      | You answered   |
|                | [ Type a message...  ] [Send] |                |
+----------------+-------------------------------+----------------+
```

**Chat box on a customer's phone**

```
+---------------------------+
| Bramble & Co         [x]  |
| You are chatting with Esi |
+---------------------------+
| Hello, how can I help?    |
|        Is this in stock?  |
|                     Sent  |
|  Reconnecting. Your       |
|  messages are safe.       |
+---------------------------+
| [ Type a message ] [Send] |
+---------------------------+
```

On phones, the agent inbox shows one part at a time: the queue, the list of chats, or one chat.

## Name

**Wicketdesk** is the suggested name. A wicket is a small window where people are served.

Checked on 24 December 2026: `wicketdesk.com` was not registered, the GitHub name `wicketdesk` was not taken, and one web search found no chat product with this name. Apache Wicket is an unrelated web framework for Java, so some searches will show both. This is not a trademark check. Do one before using the name for a real business.

Other names that were free in the same domain and GitHub check: Chatwicket, Bell and Reply.

## Not planned

AI replies, answering customers by email, WhatsApp, phone or video calls, file uploads, a mobile app, payments, automatic translation, and running the live version on several servers.

## Sample data

Two made-up companies: Bramble & Co, which sells houseplants, and Northlight Cycles, which repairs bicycles. Each has an owner, a manager and 4 to 6 agents. Each has about 300 past chats over three months, with quiet and busy hours, so the reports have something to show. All names and messages are invented.

## To test early

**Password checks on the free server.** One check took between 0.3 and 1 second on the development computer. Render's free server has a tenth of a processor, so it could take much longer. Registration is open there, so measure a sign-in on the live site. If it is too slow, use the `bcrypt` library on the server.
