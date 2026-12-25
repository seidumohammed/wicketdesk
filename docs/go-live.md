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

1. Choose a header that holds the visitor's address and that a visitor cannot fake. `cf-connecting-ip` is the first one to try, because Render's traffic passes through Cloudflare. Render's own documents do not promise it, so the next steps matter. Do not use `x-forwarded-for`: visitors can add false addresses to it.
2. **You:** set `CLIENT_ADDRESS_HEADER` to that name in Render.
3. **You:** run `node scripts/check-address-header.mjs https://wicketdesk.onrender.com cf-connecting-ip`. It tries wrong sign-ins with a different false address each time.
4. If it says SAFE, open the site on a phone without Wi-Fi and sign in. That must work, because the phone has another address. If it is refused, all visitors still share one address.
5. If it says NOT SAFE, remove the setting.

## Set up email

Without this, people who forget their password cannot get back in.

1. **You:** in Brevo, add and confirm the address that the emails come from.
2. **You:** make an API key in Brevo.
3. **You:** in Render, set `BREVO_API_KEY` to the key and `EMAIL_FROM` to the confirmed address.
4. Use "Forgot your password?" with your own account. The email should arrive within a minute, and its link should open Wicketdesk. If the link first goes through another address, turn off click tracking in Brevo.

## Set a contact address

**You:** set `CONTACT_EMAIL` in Render. The privacy page shows it, so choose one that you are happy to publish.

## If the first build fails

Render may not offer Elixir 1.20.5 or Erlang 29.1. The build log says so. The app would then need a container, which lets us choose the versions.

## Good to know

- The free server sleeps after 15 minutes without visitors. The next visitor waits about a minute. An open inbox or chat keeps it awake.
- Render's free hours are shared by every free service in the account.
- Time a sign-in. A password check is slow on purpose and may take several seconds on the small server.
- To stop new companies from signing up, set `OPEN_REGISTRATION` to `false`.
