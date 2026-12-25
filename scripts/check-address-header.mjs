// Can a visitor avoid the sign-in limit by sending a false address?
//
//     node scripts/check-address-header.mjs https://your-site.example cf-connecting-ip
//
// Set CLIENT_ADDRESS_HEADER on the server first, then give the same name here.
// It sends wrong sign-ins for a made-up person, each with another false
// address. A safe server counts them all as one visitor and stops them. This
// uses up your own tries for 15 minutes.

const [site, header] = process.argv.slice(2)
if (!site || !header) {
  console.error("Give the address of the site and the name of the header.")
  process.exit(2)
}

// More than the limit for one address, which is 30 in 15 minutes. The window
// may end in between, so there is room for two of them.
const TRIES = 62
const page = await fetch(new URL("/sign-in", site))
if (!page.ok) throw new Error(`The sign-in page answered ${page.status}.`)
const cookie = page.headers.getSetCookie().map(text => text.split(";")[0]).join("; ")
const token = (await page.text()).match(/name="_csrf_token"[^>]*value="([^"]+)"/)[1]

for (let i = 1; i <= TRIES; i++) {
  const answer = await fetch(new URL("/sign-in", site), {
    method: "POST",
    redirect: "manual",
    headers: {cookie, [header]: `198.51.100.${i}`},
    body: new URLSearchParams({
      _csrf_token: token,
      "user[email]": `nobody-${i}@check.invalid`,
      "user[password]": "not a real password",
    }),
  })
  if (answer.status === 429) {
    console.log(`SAFE. Stopped after ${i - 1} tries with ${i - 1} false addresses.`)
    process.exit(0)
  }
  if (answer.status !== 200) {
    console.log(`UNCLEAR. Try ${i} answered ${answer.status}, which is neither yes nor no.`)
    process.exit(2)
  }
}
console.log(`NOT SAFE. ${TRIES} tries got through. Remove CLIENT_ADDRESS_HEADER.`)
process.exit(1)
