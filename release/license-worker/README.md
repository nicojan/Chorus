# Chorus Plus license Worker

A Cloudflare Worker that signs a Chorus Plus license after a Polar purchase and hands it to the app.

The token format, feature ids and routes are in `docs/internal/PLUS-LICENSE.md`. Change that file and this Worker together.

## What it does

Polar sends `order.paid` to `POST /polar/webhook`. The Worker checks the signature, signs a license for the product's feature with an Ed25519 key, and stores it in D1 under the order id and checkout id. `order.refunded` marks the row refunded when the whole order was refunded; a partial refund keeps the license.

`GET /chorus/buy/<feature>` redirects to that feature's Polar checkout link. The app opens this address, so links and prices can change without an app update.

After payment, Polar sends the buyer to `GET /chorus/success?checkout_id=…`. The page polls `GET /chorus/license` every 2 seconds for up to 60 seconds, then opens `<ACTIVATE_SCHEME>://activate?license=<token>` and shows the token to copy. `ACTIVATE_SCHEME` is `chorus` in production and `chorus-debug` in the sandbox. If the webhook has not arrived after 20 seconds, the page adds `fallback=1` to about every fifth poll, and the Worker asks Polar for the checkout and issues the license from that answer. If the page times out, it tells the buyer to use Restore.

`GET /chorus/revoked` returns the list of refunded orders, signed with the license key: every order id and checkout id of a full refund. An app that holds a license fetches it about once a day and stops using any license whose order is on it. The request carries nothing, and the answer is the same for every caller, so the Worker caches it for five minutes. The format is in `docs/internal/PLUS-LICENSE.md`.

`POST /chorus/restore` takes `{ "key": "<Polar license key>" }` from the receipt email and checks the key with Polar. For a good key the Worker returns the license already stored for that order, and signs one only when there is none, so one purchase keeps one license. Each client address gets 10 calls a minute, and all callers together get 20 every 10 seconds, to stay under Polar's limit of 3 requests a second.

Restore accepts an order that is `paid` or `partially_refunded` and refuses any other status. When Polar's answer names no order, the Worker files the license under `key:<license key id>` and relies on the key's own `granted` status. A key stays granted after a refund when whoever refunds it turns off "revoke benefits" in Polar's refund form. So the Worker also remembers who bought which feature in each full refund (the customer id and the feature), and refuses a no-order restore for that customer and feature. It needs no extra Polar event or token scope for this.

If the customer has a refund on record for that feature but also holds a live license for it, Restore returns the live license instead of refusing. A live license has no refund mark and sits under an order or checkout id, never under a `key:` id. An `all` license covers any feature. This covers a duplicate purchase refunded in full and a refund followed by a new purchase. With no live license, Restore refuses.

The fallback accepts the order Polar lists for a checkout only when that order names the checkout. If Restore already filed a license under the order, the fallback returns it and attaches the checkout id. When `order.paid` finds one row under the order id and another under the checkout id, it keeps the earlier-issued license and drops the other row. The dropped license still verifies in the app, because the app checks the signature and not this table. A fallback poll gets 18 seconds in the page, since it can make the Worker call Polar twice.

The Worker records a full refund in its own table, even when no license row exists yet, so a late `order.paid`, the fallback and Restore all refuse that order. The fallback also asks Polar for the checkout's order (`GET /v1/orders/?checkout_id=…`, scope `orders:read`) and refuses a refunded one. An app that already holds a license stops using it after its next fetch of `GET /chorus/revoked`. A license restored under `key:<id>` names no order, so the list cannot name it either; with Polar-Version 2027-01 validate always returned an order, so this path should not occur.

The Worker lowercases ids from Polar before it stores or compares them, because D1 compares text exactly. It refuses a request body over 64 KB and stops reading at that size. Every Polar call times out after 8 seconds, and a timeout is an error, never a "not found".

Every call to Polar pins `Polar-Version: 2027-01`.

If the configuration is wrong, the Worker says so and does nothing else. A `REPLACE_WITH` value left in `wrangler.toml`, an empty map, a map that names a feature id Plus does not have, an organization id that is not a UUID, a missing signing key, a malformed webhook secret or a missing rate-limit binding makes the webhook answer 500, so Polar retries, and every other route answer 503. The log names the setting, never its value.

## Protecting the quota

The `fallback=1` lookup and Restore both make Polar calls on behalf of anyone who can reach the hostname. The Worker limits them by client address (by /64 for IPv6) and with the `FALLBACK_LIMITER` and `RESTORE_GLOBAL_LIMITER` bindings. Cloudflare counts each of these limits per location, not across the whole network, so a burst spread over several locations can pass them. The Worker also remembers unknown, other-organization, expired and failed checkouts for 60 seconds. A checkout that is still open is never remembered, because it may yet pay.

The only cap that holds across locations is a Cloudflare WAF rate-limiting rule on the hostname, so setting one is a required step in Setup below. The free plan includes one rule. Workers Paid is the alternative.

## What the sandbox check confirmed

On 2026-12-06 one buyer bought All Features and then Extensions in the sandbox. We refunded the first in full and the second in part. Polar's answers, with the buyer's details replaced, are in `test/fixtures/polar-sandbox-2026-12-06`, and `test/captured.test.mjs` replays them.

- With `Polar-Version: 2027-01`, validate returns `order_id` and an `order` with `status`, so Restore takes the order path.
- Validate and `order.refunded` give the same `customer_id`.
- After a full refund that kept benefits, the key still validates as `granted`, the order's status is `refunded`, and Restore returns 403.
- After a partial refund, the order's status is `partially_refunded` and Restore still returns the license.
- `order.paid` and `order.refunded` carry `product_id`, `product.id`, `customer_id` and `checkout_id`.
- On a full refund, `refunded_amount` leaves out the tax, so it does not equal `total_amount`. The Worker reads `status` instead.

Polar's refund form turns on "revoke benefits" by default. We turned it off for both refunds and have not tried a refund that revokes them.

The checkout fallback and the Cache API negative cache have not run against Polar yet.

## Setup

Run these once per environment. They need your Cloudflare and Polar logins, so only you can run them. The sandbox runs the same steps with `--env sandbox` and a `-sandbox` database name.

```sh
cd release/license-worker
npm install
npx wrangler login
npx wrangler d1 create chorus-license
```

Paste the printed `database_id` into `wrangler.toml`, then fill every `REPLACE_WITH_PRODUCTION_…` value there with the ids from the Polar dashboard. The sandbox values are already in place.

```sh
npx wrangler d1 migrations apply chorus-license --remote
npm run keygen
```

`keygen` prints a seed and a public key. The seed is the signing secret. The public key goes into the app: Release builds trust the production key, Debug builds trust the sandbox key. Run `keygen` once for each environment, because the two never share a pair.

```sh
npx wrangler secret put LICENSE_SIGNING_KEY    # the seed from keygen
npx wrangler secret put POLAR_WEBHOOK_SECRET   # whsec_… from the Polar webhook page
npx wrangler secret put POLAR_ACCESS_TOKEN     # Polar token with only checkouts:read and orders:read
npx wrangler deploy
```

For the sandbox, add `--env sandbox` to every `wrangler` command above, create `chorus-license-sandbox`, and use `npm run deploy:sandbox`.

Deploying creates the DNS record for the hostname. Then add the WAF rule, which is required. The free plan allows one rate-limiting rule per zone, and `nicojan.com` already has one for `/mcp`, so the license paths share it. In the Cloudflare dashboard, open the zone for `nicojan.com` and go to Security > WAF > Rate limiting rules, and edit `mcp-endpoint-burst-limit` so its expression reads:

```
(http.request.uri.path eq "/mcp") or (http.host in {"licenses.nicojan.com" "licenses-sandbox.nicojan.com"} and http.request.uri.path in {"/chorus/restore" "/chorus/license"})
```

It blocks a client address for 10 seconds after 20 requests in 10 seconds, counted per Cloudflare location. The success page polls 5 times in 10 seconds, well under that. Then, in Polar:

- Add a webhook for `order.paid` and `order.refunded` at `https://licenses.nicojan.com/polar/webhook`, with the raw payload format and API version 2027-01.
- Set each checkout link's success URL to `https://licenses.nicojan.com/chorus/success?checkout_id={CHECKOUT_ID}`.
- Use `https://licenses-sandbox.nicojan.com/...` for the sandbox organization.

## Testing a purchase in the sandbox

Open `https://licenses-sandbox.nicojan.com/chorus/buy/extensions`. Pay with card `4242 4242 4242 4242`, any future expiry and any CVC. The success page should open Chorus with the license and show the token. Check the row with the query below.

## Reading the D1 rows

```sh
npx wrangler d1 execute chorus-license --remote --command "SELECT order_id, checkout_id, feature, created_at, refunded_at FROM licenses ORDER BY created_at DESC LIMIT 20"
```

Add `--env sandbox` and the sandbox database name for the sandbox. The `license` column holds the token. Leave it out of a query you paste anywhere.

## Tests

```sh
npm test
```

The tests use Node's built-in runner and need Node 22.13 or later. They include the success page's script, run in a fake page with a virtual clock. They run the real migration in an in-memory SQLite database, so they never touch Cloudflare or Polar.
