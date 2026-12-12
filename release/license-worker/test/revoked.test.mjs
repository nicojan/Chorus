import assert from "node:assert/strict";
import { test } from "node:test";
import worker from "../src/index.js";
import { REVOKED_PREFIX, signRevocations } from "../src/token.js";
import { makeEnv, orderEvent, paidOrder, signedWebhook, verifyToken, withCache } from "./helpers.mjs";

const call = (env, path) => worker.fetch(new Request(`https://licenses.test${path}`), env);
const deliver = (env, body) => worker.fetch(signedWebhook(body), env);
const listFrom = async (res, publicRaw) => verifyToken((await res.json()).list, publicRaw, REVOKED_PREFIX);

test("GET /chorus/revoked signs an empty list when nothing was refunded", async () => {
  const { env, keys } = makeEnv();
  const res = await call(env, "/chorus/revoked");
  assert.equal(res.status, 200);
  const list = await listFrom(res, keys.publicRaw);
  assert.equal(list.v, 1);
  assert.equal(list.kind, "revoked");
  assert.deepEqual(list.orders, []);
  assert.match(list.issued, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
});

test("a full refund puts the order id and the checkout id on the list; a partial refund does not", async () => {
  const { env, keys } = makeEnv();
  await deliver(env, paidOrder());
  await deliver(env, paidOrder({ id: "order-0002", checkout_id: "00000002-0000-4000-8000-000000000000" }));
  await deliver(env, orderEvent("order.refunded", { id: "order-0001", checkout_id: "00000001-0000-4000-8000-000000000000", status: "refunded" }));
  await deliver(env, orderEvent("order.refunded", { id: "order-0002", checkout_id: "00000002-0000-4000-8000-000000000000", status: "partially_refunded" }));
  const list = await listFrom(await call(env, "/chorus/revoked"), keys.publicRaw);
  assert.deepEqual(list.orders, ["00000001-0000-4000-8000-000000000000", "order-0001"]);
});

test("a refund that arrives before its order is listed too", async () => {
  const { env, keys } = makeEnv();
  await deliver(env, orderEvent("order.refunded", { id: "early-order", status: "refunded" }));
  const list = await listFrom(await call(env, "/chorus/revoked"), keys.publicRaw);
  assert.deepEqual(list.orders, ["early-order"]);
});

test("a license row marked refunded under a different id is listed by both its ids", async () => {
  const { env, keys } = makeEnv();
  env.DB.raw
    .prepare("INSERT INTO licenses (order_id, checkout_id, feature, license, created_at, refunded_at) VALUES (?, ?, ?, ?, ?, ?)")
    .run("row-order", "row-checkout", "extensions", "CHORUS1.x.y", "2026-12-06T18:00:00Z", "2026-12-07T18:00:00Z");
  const list = await listFrom(await call(env, "/chorus/revoked"), keys.publicRaw);
  assert.deepEqual(list.orders, ["row-checkout", "row-order"]);
});

test("the list is never a license: its prefix and payload differ, so neither passes for the other", async () => {
  const { keys } = makeEnv();
  const token = await signRevocations(keys.seedBase64, { orders: ["o"], issued: "2026-12-06T18:00:00Z" });
  assert.ok(token.startsWith(`${REVOKED_PREFIX}.`));
  assert.equal(await verifyToken(token, keys.publicRaw, "CHORUS1"), null);
  const payload = await verifyToken(token, keys.publicRaw, REVOKED_PREFIX);
  assert.equal(payload.features, undefined, "the app refuses a license with no features");
});

test("the list is cached for five minutes, so a crowd of apps costs one query", async () => {
  const { env, keys } = makeEnv();
  await withCache(async () => {
    const first = await (await call(env, "/chorus/revoked")).json();
    await deliver(env, orderEvent("order.refunded", { id: "later-order", status: "refunded" }));
    const second = await (await call(env, "/chorus/revoked")).json();
    assert.equal(second.list, first.list);
  });
  // Without the cache the refund shows at once.
  const fresh = await listFrom(await call(env, "/chorus/revoked"), keys.publicRaw);
  assert.deepEqual(fresh.orders, ["later-order"]);
});

test("only GET is allowed", async () => {
  const { env } = makeEnv();
  const res = await worker.fetch(new Request("https://licenses.test/chorus/revoked", { method: "POST" }), env);
  assert.equal(res.status, 405);
});
