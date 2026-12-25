# Load test

**Result:** 1,000 connected customers and 50 agents on one laptop, twice in a row. Each time 9,000 messages were sent. None were lost, none were saved twice, and all 1,000 customer screens matched the database.

The first attempts failed. What they showed, and what changed, is below.

## Numbers

Measured on 25 December 2026. "Usual" is the middle value.

| | First run | Second run |
|---|---|---|
| Messages sent / saved | 9,000 / 9,000 | 9,000 / 9,000 |
| Lost / saved twice | 0 / 0 | 0 / 0 |
| Customer screens that differ from the database | 0 of 1,000 | 0 of 1,000 |
| First messages, all sent at once: slowest one saved | 1.5 s | 1.3 s |
| Until all 1,000 customers had an agent | 19.9 s | 16.6 s |
| Customer's message saved: usual | 13 ms | 11 ms |
| Customer's message saved: 95 in 100 within | 3.1 s | 2.5 s |
| Agent's reply on the customer's screen: usual | 14 ms | 11 ms |
| Agent's reply on the customer's screen: 95 in 100 within | 101 ms | 129 ms |
| All connections cut at once: everyone back after | 6.4 s | 5.3 s |
| Most memory used by the app | 749 MB | 798 MB |
| Most processor cores in use by the app | 5.4 of 12 | 5.4 of 12 |

The slow end of "customer's message saved" comes from the cut. A message written while the line is down waits in the browser until it is back, so that delay is the app doing its job.

**Computer:** Intel Core i7-1255U laptop with 12 logical processors and 15.6 GB of memory, Windows 11, PostgreSQL 16 on the same machine, 10 database connections. Only 1 to 2 GB of memory was free, and other programs were running.

## What went wrong first

| Problem | What it did | Change |
|---|---|---|
| Every open inbox drew its lists again for each change to any chat | With 1,000 new chats and 50 inboxes, that is 50,000 redraws. Giving out the chats took 157 seconds, and then an inbox did not answer for a minute | An inbox shows the first change at once and collects the rest for a quarter of a second |
| The queue and the list of colleagues' chats had no limit | Each redraw had about 950 rows. Giving out the chats was now quick (22 seconds), but agents fell behind and one waited over a minute for a question | Both lists show 50 chats and count the rest |
| Requests to hand out chats piled up | Each one looked at the whole queue again | Requests that are waiting together get one answer |
| The test measured through the app's own database connections | The rush left none free, and the test stopped itself | The measuring has a connection of its own |

The first two are real faults that a user would have felt. No ordinary test had shown them, because no ordinary test had 1,000 chats.

## What this does not show

- The customers, agents, app and database shared one computer, with no real network between them.
- Each agent could have 20 chats, not the usual 4, so that all customers had someone to talk to.
- It lasted about two minutes. Memory that grows slowly over days would not show.
- Two good runs are not a promise. The highest number that works was not looked for.
- It says nothing about the free server, which has a tenth of a processor and 512 MB of memory. This test used more memory than that.

How it works and how to run it is in [load/README.md](../load/README.md).
