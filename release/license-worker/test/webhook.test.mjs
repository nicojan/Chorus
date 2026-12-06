import assert from "node:assert/strict";
import { test } from "node:test";
import { verifyWebhook } from "../src/webhook.js";
import { WEBHOOK_SECRET, signedWebhook } from "./helpers.mjs";

const BODY = '{"type":"order.paid","data":{"id":"o1"}}';
const check = (request, extra = {}) =>
  verifyWebhook({ secret: WEBHOOK_SECRET, headers: request.headers, body: BODY, ...extra });

test("accepts a Standard Webhooks signature (secret minus whsec_, base64-decoded)", async () => {
  assert.equal(await check(signedWebhook(BODY, { form: "standard" })), true);
});

test("accepts a legacy signature (UTF-8 bytes of the whole whsec_ string)", async () => {
  assert.equal(await check(signedWebhook(BODY, { form: "legacy" })), true);
});

test("accepts when one of several space-separated signatures matches", async () => {
  const good = signedWebhook(BODY).headers.get("webhook-signature");
  const headers = new Headers(signedWebhook(BODY).headers);
  headers.set("webhook-signature", `v1,AAAA v2,zzzz ${good}`);
  assert.equal(await verifyWebhook({ secret: WEBHOOK_SECRET, headers, body: BODY }), true);
});

test("rejects a signature made with another secret", async () => {
  const other = `whsec_${Buffer.from("some-other-secret-key-0123456789").toString("base64")}`;
  assert.equal(await check(signedWebhook(BODY, { secret: other })), false);
});

test("rejects a body that changed after signing", async () => {
  assert.equal(await check(signedWebhook(BODY), { body: BODY.replace("o1", "o2") }), false);
});

test("rejects a timestamp more than 5 minutes old or ahead, accepts one inside the window", async () => {
  const now = Math.floor(Date.now() / 1000);
  assert.equal(await check(signedWebhook(BODY, { ts: now - 301 })), false);
  assert.equal(await check(signedWebhook(BODY, { ts: now + 301 })), false);
  assert.equal(await check(signedWebhook(BODY, { ts: now - 290 })), true);
});

test("rejects a request with a missing header", async () => {
  for (const name of ["webhook-id", "webhook-timestamp", "webhook-signature"]) {
    const headers = new Headers(signedWebhook(BODY).headers);
    headers.delete(name);
    assert.equal(await verifyWebhook({ secret: WEBHOOK_SECRET, headers, body: BODY }), false, name);
  }
});

test("rejects garbage in the signature header and an empty secret", async () => {
  const headers = new Headers(signedWebhook(BODY).headers);
  headers.set("webhook-signature", "v1,%%%not-base64%%%");
  assert.equal(await verifyWebhook({ secret: WEBHOOK_SECRET, headers, body: BODY }), false);
  assert.equal(await verifyWebhook({ secret: "", headers: signedWebhook(BODY).headers, body: BODY }), false);
});
