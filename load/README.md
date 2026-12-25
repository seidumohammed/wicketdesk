# Load test

```
bash load/run.sh                 # 1,000 customers, 50 agents, 4 questions each, in 60 seconds
bash load/run.sh 200 10 4 60     # customers, agents, questions each, seconds
```

It needs the local PostgreSQL from the main README, and Git Bash on Windows. It uses its own database, `wicketdesk_load`, and empties it at each start. The program refuses to start on any other database. The results are in [docs/load-test.md](../docs/load-test.md).

## What it does

1. Starts the live version of the app, with its usual settings and limits.
2. Signs in the agents, who each open the real inbox page.
3. Connects the customers. They run the same code as the chat page.
4. Every customer writes at the same moment, which is harder than a normal day.
5. Customers then ask their questions at random times. The agent who has the chat opens it, waits until the question is on the page, and answers.
6. Half way through, all customer connections are cut at once.
7. At the end it compares three things for every chat: what was sent, what is in the database, and what is on the customer's screen.

## What it does not show

- Everything runs on one computer: the app, the database and the 1,050 people. They compete for the same processor, so a separate server would do better.
- There is no real network, so the delays leave out the distance to a server.
- The agents never pause to think, and they read the page's updates without drawing them.
- It lasts about two minutes. Problems that need hours, such as slowly growing memory, would not show.
