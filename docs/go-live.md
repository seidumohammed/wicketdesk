# Putting Wicketdesk online

Render runs the app and Neon holds the database. Both have a free plan. Steps marked **you** need your accounts. Never paste a database address into a chat, a file or a commit.

## Steps

1. **Database (you).** In Neon, create a project called `wicketdesk` in Frankfurt with PostgreSQL 16 or later. In the connection window, turn off "Connection pooling", then copy the address. Its host name must not contain `-pooler`.
2. **App (you).** In Render, choose New, then Blueprint, and pick the `wicketdesk` repository. Render reads `render.yaml` and asks for `DATABASE_URL`. Paste the Neon address there.

The first start creates the tables. No sample accounts are loaded, because companies sign up for their own.

## Check the live app

- `/health` answers `ok`.
- "Create your desk" makes a company and opens its inbox.
- A message from its chat page reaches the inbox, and the reply comes back.
- The browser console shows no errors.

## Set the visitor's address

Until this is done, all visitors share the same limits, because the app sees only Render's own address.

1. Find a header that holds the visitor's address and that Render replaces when a visitor sends a false one.
2. Set `CLIENT_ADDRESS_HEADER` to its name in Render.
3. Send wrong sign-ins with a different false address each time. After 30 the app must still answer 429. If it does not, remove the setting.

## If the first build fails

Render may not offer Elixir 1.20.5 or Erlang 29.1. The build log says so. The app would then need a container, which lets us choose the versions.

## Good to know

- The free server sleeps after 15 minutes without visitors. The next visitor waits about a minute. An open inbox or chat keeps it awake.
- Render's free hours are shared by every free service in the account.
- Time a sign-in. A password check is slow on purpose and may take several seconds on the small server.
- To stop new companies from signing up, set `OPEN_REGISTRATION` to `false`.
