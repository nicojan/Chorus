// Replays what Polar's sandbox actually sent on 2026-12-06 (API version 2027-01):
// two purchases by one customer, a full refund of the first and a partial refund
// of the second. Fixtures are the captured bodies with the buyer's name, email,
// address and license keys replaced; every id is as Polar sent it.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import worker from "../src/index.js";
import { jsonResponse, makeEnv, signedWebhook, verifyToken, withFetch } from "./helpers.mjs";

const fixture = (name) => readFileSync(new URL(`./fixtures/polar-sandbox-2026-12-06/${name}`, import.meta.url), "utf8");
const json = (name) => JSON.parse(fixture(name));

// The sandbox ids from wrangler.toml [env.sandbox].
const sandboxEnv = () =>
  makeEnv({
    PRODUCTS: { "8a732814-ef75-4ec4-83c7-bec3d5cb8bf4": "extensions", "680af0d3-763b-4893-a490-d730f66fb15b": "all" },
    BENEFITS: { "eaa69810-6207-443b-9737-2b93a60611de": "extensions", "ed728686-e3e3-4019-b527-79dca7f95ef4": "all" },
  });

const ORDER_ALL = "37625fee-5641-437f-9630-71684ca3309d";
const ORDER_EXT = "6563872e-ae89-4790-8bd2-4300df776c7c";
const KEY = "CHORUS-TEST-0000-0000-5678";

const deliver = (env, name) => worker.fetch(signedWebhook(fixture(name)), env);
const restoreWith = (env, validateFixture) =>
  withFetch(
    () => jsonResponse(json(validateFixture)),
    () =>
      worker.fetch(
        new Request("https://licenses.test/chorus/restore", { method: "POST", body: JSON.stringify({ key: KEY }), headers: { "CF-Connecting-IP": "203.0.113.7" } }),
        env,
      ),
  );
const row = (env, orderId) => env.DB.raw.prepare("SELECT * FROM licenses WHERE order_id = ?").get(orderId);

test("captured: the real order.paid issues an all license under its order and checkout, with its customer", async () => {
  const { env, keys } = sandboxEnv();
  assert.equal((await deliver(env, "order-paid-all.json")).status, 200);
  const stored = row(env, ORDER_ALL);
  assert.equal(stored.checkout_id, "04634a7b-45ef-416e-8f82-6339452b2016");
  assert.equal(stored.feature, "all");
  assert.equal(stored.customer_id, "1e77f889-7829-435a-b156-d13449d3eb34");
  assert.deepEqual((await verifyToken(stored.license, keys.publicRaw)).features, ["all"]);
});

test("captured: the real validate answer names the order, so Restore returns the license the webhook issued", async () => {
  const { env } = sandboxEnv();
  await deliver(env, "order-paid-all.json");
  const res = await restoreWith(env, "validate-paid.json");
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, row(env, ORDER_ALL).license);
});

test("captured: validate and order.refunded give the same customer id", () => {
  assert.equal(json("validate-refunded.json").customer_id, json("order-refunded-all-full.json").data.customer_id);
});

test("captured: a full refund with benefits kept leaves the key granted, and Restore refuses it", async () => {
  const { env } = sandboxEnv();
  await deliver(env, "order-paid-all.json");
  assert.equal((await deliver(env, "order-refunded-all-full.json")).status, 200);
  assert.ok(row(env, ORDER_ALL).refunded_at, "row marked refunded");
  assert.equal(json("validate-refunded.json").status, "granted");
  assert.equal((await restoreWith(env, "validate-refunded.json")).status, 403);
});

test("captured: a full refund also refuses a no-order restore for that customer and feature", async () => {
  const { env } = sandboxEnv();
  await deliver(env, "order-paid-all.json");
  await deliver(env, "order-refunded-all-full.json");
  const noOrder = { ...json("validate-refunded.json"), order: null, order_id: null };
  const res = await withFetch(
    () => jsonResponse(noOrder),
    () => worker.fetch(new Request("https://licenses.test/chorus/restore", { method: "POST", body: JSON.stringify({ key: KEY }), headers: { "CF-Connecting-IP": "203.0.113.8" } }), env),
  );
  assert.equal(res.status, 403);
});

test("captured: a partial refund keeps the license, and Restore still returns it", async () => {
  const { env } = sandboxEnv();
  await deliver(env, "order-paid-extensions.json");
  assert.equal((await deliver(env, "order-refunded-extensions-partial.json")).status, 200);
  assert.equal(row(env, ORDER_EXT).refunded_at, null);
  const res = await restoreWith(env, "validate-partially-refunded.json");
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, row(env, ORDER_EXT).license);
});

test("captured: a Polar full refund leaves the tax out of refunded_amount, so the Worker must read status, not amounts", () => {
  const data = json("order-refunded-all-full.json").data;
  assert.equal(data.status, "refunded");
  assert.notEqual(data.refunded_amount, data.total_amount);
});
