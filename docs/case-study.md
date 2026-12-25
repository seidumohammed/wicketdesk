# Case study: a support chat that keeps its messages

Wicketdesk is a live chat desk. A company puts a chat box on its website and its staff answer from a shared inbox. It was built in eight stages with Elixir, Phoenix LiveView, TypeScript and PostgreSQL, and it is open for real companies at [wicketdesk.onrender.com](https://wicketdesk.onrender.com).

## The problem

Sending text from one browser to another is easy. The hard part is what happens when something breaks in the middle of a chat:

- The customer's train enters a tunnel just as they press Send. Was it sent?
- The agent's internet drops. Has the agent gone, or will they be back in five seconds?
- Two agents press "Take this chat" at the same moment.
- The server restarts, and for a moment everyone looks offline.

## Four decisions that carry the rest

**The database decides, and live updates only announce.** A message is saved before anyone sees it. If an announcement is lost, the page notices a gap in the message numbers and asks for the missing ones.

**The sender names each message.** The browser gives a message its ID before sending. If the answer is lost, it sends again, and the server returns the first copy. That is why a bad line causes neither lost nor double messages.

**Every move of a chat has a version number.** A request that carries an old number is refused. Someone who acts on an old page cannot undo a newer move, and the text they typed stays.

**A deadline is saved, not only timed.** When an agent disappears, "move at 14:03:30" is written to the database. A crash or restart does not lose it. After a restart everyone gets a fresh 30 seconds, because the server cannot know who was really there.

## How each claim was tested

| Claim | Test |
|---|---|
| Nothing is lost or doubled | The real customer code in two tabs, with the line cut at random. Then 1,000 customers with every line cut at once |
| One chat, one agent | Many agents try to take one chat at the same moment, on separate database connections |
| A chat moves once | Two real servers on one database, one of them stopped without warning |
| The figures are right | Every number counted a second time from the raw rows, without SQL |
| Companies are separate | Each page and channel is tried with another company's data |

## What went wrong

**The inbox was fine with 10 chats and unusable with 1,000.** Each open inbox drew every list again for each change to any chat. Giving out 1,000 chats took 157 seconds, and after that agents waited over a minute for a question to appear. Collecting changes for a quarter of a second and showing at most 50 rows brought it to under 20 seconds, with replies on the customer's screen in about 14 thousandths of a second. The [load test](load-test.md) has the numbers.

**All tests passed and the password form still did not work.** The form sent its text with a method that the server did not accept. My tests posted straight to the address and never looked at the form. I saw it only by using the page. Now a test reads every form and checks that its address exists.

**A deleted chat could make a customer's page ignore new messages.** The new chat started again at number 1, and the open page had already seen number 1. The page is now told to start again.

## What was left out on purpose

- **A job library.** The usual one asks the database regularly, which would keep the free database awake. The few timers here are small processes with their deadlines in the database.
- **A process for each chat.** It would hold a second copy of what the database already knows, and the two could disagree.
- **Stored totals for reports.** Reading 24,000 chats took under two seconds. Totals would be faster, and one more thing that can be wrong.

## Is it ready for a real company?

Ready to try, not ready to depend on. What is missing is listed in [PLAN.md](../PLAN.md#real-companies). The largest items are a paid server that does not sleep, a tested setting that gives each visitor separate limits, a lawyer's look at the privacy page, and someone who is told when the site fails.

[Accessibility](accessibility.md) was checked by tool and keyboard, but not with a real screen reader. [Security](security.md) was checked by the builder, not by someone independent.
