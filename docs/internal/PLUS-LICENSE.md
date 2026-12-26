# Chorus Plus: license format and Worker contract

The single source of truth for the license token that `release/license-worker` signs and the app checks (`Chorus/Plus/License.swift`). Change both sides together, and bump `v` for any change an older app could misread.

## Features

| Feature id | What it unlocks | Polar product |
|---|---|---|
| `extensions` | Web extensions and the extension catalog | Chorus Plus: Extensions (US$3) |
| `customJavaScript` | Custom JavaScript in Edit Service | Chorus Plus: Custom JavaScript (US$3) |
| `everySpace` | Services shown in every space | Chorus Plus: Services in Every Space (US$3) |
| `macApps` | Mac apps in the rail | Chorus Plus: Mac Apps in the Rail (US$3) |
| `all` | Every feature, including ones added later | Chorus Plus: All Features (US$10) |

An app that meets a feature id it does not know ignores that id and still accepts the rest of the license.

## Token

```
CHORUS1.<payload>.<signature>
```

- `payload`: base64url, no padding, of the UTF-8 JSON bytes below. The app verifies the signature over these exact bytes before it parses them, so the JSON need not be canonical.
- `signature`: base64url, no padding, of the 64-byte Ed25519 signature of the decoded payload bytes.
- Everything is ASCII, so the token fits in a URL query value without escaping beyond what `URLComponents` does.

Payload:

```json
{ "v": 1, "features": ["extensions"], "order": "<Polar order id or checkout id>", "issued": "2026-12-06T18:00:00Z" }
```

- `v`: integer, 1. The app reads `v` before any other field and refuses any other value as "needs a newer Chorus", keeping the license for a later version; a later format may change every other field. The list below follows the same rule.
- `features`: non-empty array of feature ids.
- `order`: the Polar order id the license came from. Two exceptions: the checkout id when the success page's fallback signed it before the webhook arrived, and `key:<license key id>` when a restore found no order id. Shown in Settings so a buyer can quote it in an email. The app treats it as optional. No name or email goes in a license.
- `issued`: RFC 3339 UTC timestamp. Shown only; licenses never expire.

## Keys

- Ed25519. The Worker holds the private key as the secret `LICENSE_SIGNING_KEY`: the 32-byte seed, base64 (standard alphabet). The app holds public keys as 32 raw bytes, base64.
- Production and sandbox have separate key pairs. Release builds trust the production key only. Debug builds trust the sandbox key and the unit-test key.

## Worker endpoints (host `licenses.nicojan.com`, sandbox `licenses-sandbox.nicojan.com`)

| Route | Does |
|---|---|
| `POST /polar/webhook` | Verifies Polar's signature. On `order.paid`, signs a license for the product's feature and stores it in D1 keyed by order id and checkout id. On `order.refunded` for a full refund, records the refund and marks the row; a partial refund keeps the license. Idempotent. |
| `GET /chorus/buy/<feature>` | 302 to that feature's Polar checkout link. The app opens this, never the Polar URL, so links and prices can change without an app update. |
| `GET /chorus/success?checkout_id=…` | HTML page. Finds the license by checkout id (polls briefly while the webhook is in flight, then asks Polar), opens `<scheme>://activate?license=<token>`, and shows the token to copy by hand. |
| `GET /chorus/license?checkout_id=…` | JSON `{ "license": "<token>" }` or 404; what the success page polls. With `fallback=1` (the page adds it after 20 s) and no row yet, it asks Polar for the checkout and signs from a `succeeded` checkout of this organization. Rate-limited per client and overall. |
| `GET /chorus/revoked` | JSON `{ "list": "CHORUSREVOKED1.…" }`: the signed list of refunded orders (below). Same for every caller, takes no parameters, cached for five minutes. |
| `POST /chorus/restore` | Body `{ "key": "CHORUS-…" }` (the Polar license key from the receipt). Rate-limited per client. Checks the key with Polar's public validate endpoint (status must be `granted`, order not refunded), maps its benefit to a feature, and returns the license already stored for that order, or signs one. Errors come back as `{ "error": "<sentence for the user>" }`, which the app shows as is. |

Every route refuses an order that `order.refunded` recorded, even when the refund arrived before any license existed. Every Polar request pins `Polar-Version: 2027-01`.

## Refunded orders

```
CHORUSREVOKED1.<payload>.<signature>
```

Signed with the license key, the same way as a license. Payload:

```json
{ "v": 1, "kind": "revoked", "orders": ["<order id>", "<checkout id>"], "issued": "2026-12-06T18:00:00Z" }
```

- `orders`: every id a refunded license may carry as its `order`: the order id and checkout id of each full refund, and of each license row marked refunded. Sorted, lowercase. `key:` ids are never listed, since they name no order.
- `kind` must be `revoked`. The prefix and `kind` keep a list from passing for a license and the other way round; a license has no `kind`, and the app refuses a license with no `features`.
- `issued` is required. The app keeps the newest list it has verified and ignores an older one, so a stale copy cannot bring a refunded license back.

The app fetches the list only while Plus is on and it holds at least one license: 30 seconds after launch, then whenever a day has passed since the last fetch that verified (it asks every hour). A license whose `order` is on the list grants nothing; the app keeps the token and Settings marks it refunded, so a later list without that order brings it back. Pasting or restoring a listed license is refused. Extensions already running when a list arrives keep running until Chorus restarts.

## App URL scheme

`chorus://activate?license=<token>` adds the license. Debug builds register `chorus-debug://` instead (`CHORUS_URL_SCHEME` in `project.yml`), and the sandbox Worker's success page uses that one, so a sandbox license never reaches the installed release copy. While Plus is switched off the app ignores the link. The app checks the signature before it stores anything and says what it unlocked, or why it refused.
