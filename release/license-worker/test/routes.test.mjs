import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";
import worker from "../src/index.js";
import { successPageScript } from "../src/success-page.js";
import {
  BENEFIT_ALL,
  BENEFIT_EXT,
  ORG_ID,
  captureLogs,
  recordingLimiter,
  withCache,
  PRODUCT_ALL,
  PRODUCT_EXT,
  fakeLimiter,
  jsonResponse,
  makeEnv,
  orderEvent,
  paidOrder,
  signedWebhook,
  verifyToken,
  withFetch,
} from "./helpers.mjs";

const call = (env, path, init) => worker.fetch(new Request(`https://licenses.test${path}`, init), env);
const rows = (env) => env.DB.raw.prepare("SELECT * FROM licenses").all();
const deliver = (env, body, opts) => worker.fetch(signedWebhook(body, opts), env);
const restore = (env, body, ip = "203.0.113.1") =>
  call(env, "/chorus/restore", {
    method: "POST",
    body: typeof body === "string" ? body : JSON.stringify(body),
    headers: { "CF-Connecting-IP": ip },
  });

// ---- webhook ----

test("order.paid stores a license for the product's feature, signed by the Worker key", async () => {
  const { env, keys } = makeEnv();
  const res = await deliver(env, paidOrder());
  assert.equal(res.status, 200);
  const [row] = rows(env);
  assert.equal(row.order_id, "order-0001");
  assert.equal(row.checkout_id, "00000001-0000-4000-8000-000000000000");
  assert.equal(row.feature, "extensions");
  assert.equal(row.refunded_at, null);
  const payload = await verifyToken(row.license, keys.publicRaw);
  assert.deepEqual(payload.features, ["extensions"]);
  assert.equal(payload.order, "order-0001");
});

test("the all product yields the all feature", async () => {
  const { env, keys } = makeEnv();
  await deliver(env, paidOrder({ product_id: PRODUCT_ALL }));
  assert.deepEqual((await verifyToken(rows(env)[0].license, keys.publicRaw)).features, ["all"]);
});

test("a webhook with a bad signature is refused and stores nothing", async () => {
  const { env } = makeEnv();
  const res = await deliver(env, paidOrder(), { secret: "whsec_" + Buffer.from("wrong-secret-wrong-secret-wrong").toString("base64") });
  assert.equal(res.status, 401);
  assert.equal(rows(env).length, 0);
});

test("a legacy-signed webhook is accepted end to end", async () => {
  const { env } = makeEnv();
  assert.equal((await deliver(env, paidOrder(), { form: "legacy" })).status, 200);
  assert.equal(rows(env).length, 1);
});

test("a repeated delivery leaves one row and the first license", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  const first = rows(env)[0].license;
  await new Promise((r) => setTimeout(r, 1100)); // a second later, the re-signed token would differ
  const again = await deliver(env, paidOrder(), { id: "msg_2" });
  assert.equal(again.status, 200);
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].license, first);
});

test("an unknown product returns 200 and issues no license", async () => {
  const { env } = makeEnv();
  const res = await deliver(env, paidOrder({ product_id: "some-other-product" }));
  assert.equal(res.status, 200);
  assert.equal(rows(env).length, 0);
});

test("order.refunded marks the row refunded; the license endpoint then returns 404", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  assert.equal((await call(env, "/chorus/license?checkout_id=00000001-0000-4000-8000-000000000000")).status, 200);
  const res = await deliver(env, orderEvent("order.refunded", { id: "order-0001", checkout_id: "00000001-0000-4000-8000-000000000000", status: "refunded" }));
  assert.equal(res.status, 200);
  assert.ok(rows(env)[0].refunded_at);
  assert.equal((await call(env, "/chorus/license?checkout_id=00000001-0000-4000-8000-000000000000")).status, 404);
});

test("a refund for an order we never saw is accepted and creates nothing", async () => {
  const { env } = makeEnv();
  assert.equal((await deliver(env, orderEvent("order.refunded", { id: "ghost-order-1", status: "refunded" }))).status, 200);
  assert.equal(rows(env).length, 0);
});

// ---- buy ----

test("GET /chorus/buy/<feature> redirects 302 to the configured link; unknown feature is 404", async () => {
  const { env } = makeEnv();
  const res = await call(env, "/chorus/buy/extensions");
  assert.equal(res.status, 302);
  assert.equal(res.headers.get("location"), "https://polar.test/checkout/ext");
  assert.equal((await call(env, "/chorus/buy/nope")).status, 404);
  assert.equal((await call(env, "/chorus/buy/__proto__")).status, 404);
  assert.equal((await call(env, "/chorus/buy/%E0%A4%A")).status, 404);
});

// ---- license lookup ----

test("GET /chorus/license returns the stored token for a checkout id, 404 otherwise, 400 for a bad id", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  const res = await call(env, "/chorus/license?checkout_id=00000001-0000-4000-8000-000000000000");
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, rows(env)[0].license);
  assert.equal((await call(env, "/chorus/license?checkout_id=00009999-0000-4000-8000-000000000000")).status, 404);
  assert.equal((await call(env, "/chorus/license?checkout_id=a'%20OR%201=1")).status, 400);
  assert.equal((await call(env, "/chorus/license")).status, 400);
});

test("with fallback=1 and no row, the license is issued from Polar's checkout and keyed by checkout id", async () => {
  const { env, keys } = makeEnv();
  await withFetch(
    () => jsonResponse({ id: "00000002-0000-4000-8000-000000000000", status: "succeeded", organization_id: ORG_ID, product_id: PRODUCT_EXT }),
    async (calls) => {
      const res = await call(env, "/chorus/license?checkout_id=00000002-0000-4000-8000-000000000000&fallback=1");
      assert.equal(res.status, 200);
      assert.equal(calls[0].url, "https://polar.test/v1/checkouts/00000002-0000-4000-8000-000000000000");
      assert.equal(calls[0].init.headers.authorization, "Bearer polar_oat_test");
      assert.equal(calls[0].init.headers["Polar-Version"], "2027-01");
      const payload = await verifyToken((await res.json()).license, keys.publicRaw);
      assert.equal(payload.order, "00000002-0000-4000-8000-000000000000");
      assert.deepEqual(payload.features, ["extensions"]);
    },
  );
  assert.equal(rows(env)[0].order_id, "00000002-0000-4000-8000-000000000000");
});

test("without fallback=1 Polar is never called; an unpaid checkout issues nothing", async () => {
  const { env } = makeEnv();
  await withFetch(
    () => jsonResponse({ status: "open", organization_id: ORG_ID, product_id: PRODUCT_EXT }),
    async (calls) => {
      assert.equal((await call(env, "/chorus/license?checkout_id=00000003-0000-4000-8000-000000000000")).status, 404);
      assert.equal(calls.length, 0);
      assert.equal((await call(env, "/chorus/license?checkout_id=00000003-0000-4000-8000-000000000000&fallback=1")).status, 404);
      assert.equal(calls.length, 1);
    },
  );
  assert.equal(rows(env).length, 0);
});

test("a refund after a checkout-keyed license still revokes it", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse({ status: "succeeded", organization_id: ORG_ID, product_id: PRODUCT_EXT }), () =>
    call(env, "/chorus/license?checkout_id=00000004-0000-4000-8000-000000000000&fallback=1"),
  );
  await deliver(env, orderEvent("order.refunded", { id: "real-order-id", checkout_id: "00000004-0000-4000-8000-000000000000", status: "refunded" }));
  assert.equal((await call(env, "/chorus/license?checkout_id=00000004-0000-4000-8000-000000000000")).status, 404);
});

// ---- success page ----

test("the success page is self-contained, polls every 2 s for 60 s, and its script parses", async () => {
  const { env } = makeEnv();
  const res = await call(env, "/chorus/success?checkout_id=00000001-0000-4000-8000-000000000000");
  assert.equal(res.status, 200);
  assert.match(res.headers.get("content-type"), /text\/html/);
  const html = await res.text();
  assert.match(html, /POLL_MS = 2000/);
  assert.match(html, /LIMIT_MS = 60000/);
  assert.match(html, /"chorus"/);
  assert.match(html, /:\/\/activate\?license=/);
  assert.match(html, /<textarea id="token" readonly/);
  assert.match(html, /Open Chorus/);
  assert.match(html, /Restore/);
  assert.doesNotMatch(html, /(src|href)=["']https?:/, "no external assets");
  new vm.Script(successPageScript("00000001-0000-4000-8000-000000000000", "chorus")); // throws on a syntax error
});

test("the success page refuses a checkout id with odd characters and never reflects it", async () => {
  const { env } = makeEnv();
  for (const bad of ["x</script><script>alert(1)</script>", "a b c d e f g h", "short"]) {
    const res = await call(env, `/chorus/success?checkout_id=${encodeURIComponent(bad)}`);
    assert.equal(res.status, 400);
    assert.doesNotMatch(await res.text(), /script/);
  }
});

test("script embedding neutralizes characters that could end the script block", () => {
  const script = successPageScript("</script><img src=x onerror=1>", "chorus");
  assert.doesNotMatch(script, /<\/script>/);
  assert.match(script, /\\u003c/);
});

// ---- restore ----

// Polar's real validate answer, captured from the sandbox on 2026-12-06 with
// Polar-Version 2027-01 (test/fixtures/polar-sandbox-2026-12-06), with the ids
// these tests configure put in place of the sandbox ones.
const CAPTURED_VALIDATE = JSON.parse(
  readFileSync(new URL("./fixtures/polar-sandbox-2026-12-06/validate-paid.json", import.meta.url), "utf8"),
);
const KEY_ID = "508176f7-065a-4b5d-b524-4e9c8a11ed63";
const TEST_CUSTOMER = "992fae2a-2a17-4b7a-8d9e-e287cf90131b";
const grantedKey = (over = {}) => ({
  ...CAPTURED_VALIDATE,
  id: KEY_ID,
  organization_id: ORG_ID,
  customer_id: TEST_CUSTOMER,
  customer: { ...CAPTURED_VALIDATE.customer, id: TEST_CUSTOMER, organization_id: ORG_ID },
  benefit_id: BENEFIT_EXT,
  order_id: "order-0009",
  order: { ...CAPTURED_VALIDATE.order, id: "order-0009", status: "paid", paid: true },
  ...over,
});
const KEY = "CHORUS-TEST-0000-0000-5678";

test("restore: a granted key on a paid order returns a signed license and sends the org id", async () => {
  const { env, keys } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey()), async (calls) => {
    const res = await restore(env, { key: KEY });
    assert.equal(res.status, 200);
    const payload = await verifyToken((await res.json()).license, keys.publicRaw);
    assert.deepEqual(payload.features, ["extensions"]);
    assert.equal(payload.order, "order-0009");
    assert.equal(calls[0].url, "https://polar.test/v1/customer-portal/license-keys/validate");
    assert.deepEqual(JSON.parse(calls[0].init.body), { key: KEY, organization_id: ORG_ID });
    assert.equal(calls[0].init.headers.authorization, undefined, "public endpoint: no token");
    assert.equal(calls[0].init.headers["Polar-Version"], "2027-01");
  });
});

test("restore: the all benefit maps to the all feature", async () => {
  const { env, keys } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ benefit_id: BENEFIT_ALL })), async () => {
    const payload = await verifyToken((await (await restore(env, { key: KEY })).json()).license, keys.publicRaw);
    assert.deepEqual(payload.features, ["all"]);
  });
});

test("restore: a refunded or unpaid order is refused", async () => {
  const { env } = makeEnv();
  for (const order of [{ id: "o", status: "refunded", paid: true }, { id: "o", status: "pending", paid: false }]) {
    await withFetch(() => jsonResponse(grantedKey({ order })), async () => {
      assert.equal((await restore(env, { key: KEY })).status, 403, JSON.stringify(order));
    });
  }
});

test("restore: an order our own table has refunded is refused even if Polar still says paid", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ id: "order-0009", checkout_id: "00000009-0000-4000-8000-000000000000" }));
  await deliver(env, orderEvent("order.refunded", { id: "order-0009", checkout_id: "00000009-0000-4000-8000-000000000000", status: "refunded" }));
  await withFetch(() => jsonResponse(grantedKey()), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 403);
  });
});

test("restore: a key that is not granted, unknown to Polar, or for another benefit is refused", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ status: "revoked" })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404);
  });
  await withFetch(() => jsonResponse({ error: "ResourceNotFound" }, 404), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404);
  });
  await withFetch(() => jsonResponse(grantedKey({ benefit_id: "other-benefit" })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404);
  });
});

test("restore: a Polar outage is a 502", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse({}, 500), async () => assert.equal((await restore(env, { key: KEY })).status, 502));
  await withFetch(() => { throw new Error("network"); }, async () => assert.equal((await restore(env, { key: KEY })).status, 502));
});

test("restore: bad keys are rejected before Polar is called", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey()), async (calls) => {
    for (const body of [{}, { key: 42 }, { key: "" }, { key: "short" }, { key: "has space in it 1234" }, { key: "A".repeat(200) }, "not json", { key: "../../etc/passwd" }]) {
      assert.equal((await restore(env, body)).status, 400, JSON.stringify(body));
    }
    assert.equal(calls.length, 0);
  });
});

test("restore: the 11th call in a minute from one address is 429; another address is unaffected", async () => {
  const { env } = makeEnv({ RESTORE_LIMITER: fakeLimiter(10) });
  await withFetch(() => jsonResponse(grantedKey()), async () => {
    for (let i = 0; i < 10; i++) assert.equal((await restore(env, { key: KEY }, "198.51.100.7")).status, 200);
    assert.equal((await restore(env, { key: KEY }, "198.51.100.7")).status, 429);
    assert.equal((await restore(env, { key: KEY }, "198.51.100.8")).status, 200);
  });
});

test("restore: neither the key nor the response body appears in errors or logs", async () => {
  const { env } = makeEnv();
  const logged = [];
  const originals = { log: console.log, error: console.error };
  console.log = console.error = (...args) => logged.push(args.join(" "));
  try {
    await withFetch(() => jsonResponse(grantedKey({ status: "revoked" })), async () => {
      const res = await restore(env, { key: KEY });
      assert.ok(!(await res.text()).includes(KEY));
    });
    await withFetch(() => jsonResponse({}, 500), async () => {
      assert.ok(!(await (await restore(env, { key: KEY })).text()).includes(KEY));
    });
  } finally {
    Object.assign(console, originals);
  }
  assert.ok(!logged.join("\n").includes(KEY));
});

// ---- follow-up: no order id, one token per order, partial refunds ----

test("webhook: order.paid without an order id returns 200, logs, and stores nothing", async () => {
  const { env } = makeEnv();
  const originals = { log: console.log, error: console.error };
  const logged = [];
  console.log = console.error = (...a) => logged.push(a.join(" "));
  try {
    const res = await deliver(env, paidOrder({ id: undefined }));
    assert.equal(res.status, 200);
  } finally {
    Object.assign(console, originals);
  }
  assert.equal(rows(env).length, 0);
  assert.ok(logged.length > 0, "the refusal is logged");
});

test("restore: no order id signs with order = key:<license key id> and stores the row under it", async () => {
  const { env, keys } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ order: null, order_id: null })), async () => {
    const res = await restore(env, { key: KEY });
    assert.equal(res.status, 200);
    const payload = await verifyToken((await res.json()).license, keys.publicRaw);
    assert.equal(payload.order, `key:${KEY_ID}`);
    assert.deepEqual(payload.features, ["extensions"]);
    await new Promise((r) => setTimeout(r, 1100));
    assert.equal((await (await restore(env, { key: KEY })).json()).license, rows(env)[0].license, "second restore reuses the row");
  });
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].order_id, `key:${KEY_ID}`);
});

test("restore: a paid order object with no id falls back to the key id", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ order: { status: "paid", paid: true }, order_id: null })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 200);
  });
  assert.equal(rows(env)[0].order_id, `key:${KEY_ID}`);
});

test("restore: with no order id and no key id there is nothing to sign for: generic 502, logged, no row", async () => {
  const { env } = makeEnv();
  const logs = await captureLogs(() =>
    withFetch(() => jsonResponse(grantedKey({ order: null, order_id: null, id: undefined })), async () => {
      const res = await restore(env, { key: KEY });
      assert.equal(res.status, 502);
      assert.ok(!(await res.text()).includes(KEY));
    }),
  );
  assert.ok(logs.length > 0);
  assert.equal(rows(env).length, 0);
});

test("restore: order_id alone (no order object) is enough to sign", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ order: null, order_id: "order-0010" })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 200);
  });
  assert.equal(rows(env)[0].order_id, "order-0010");
});

test("restore: an order the webhook already stored gets that stored license back, not a new one", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ id: "order-0009", checkout_id: "00000009-0000-4000-8000-000000000000" }));
  const stored = rows(env)[0].license;
  await new Promise((r) => setTimeout(r, 1100)); // a fresh signature would carry a later issued time
  await withFetch(() => jsonResponse(grantedKey()), async () => {
    assert.equal((await (await restore(env, { key: KEY })).json()).license, stored);
  });
  assert.equal(rows(env).length, 1);
});

test("restore: the first restore stores a row with no checkout id; the second returns the same token", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey()), async () => {
    const first = (await (await restore(env, { key: KEY })).json()).license;
    const [row] = rows(env);
    assert.equal(row.order_id, "order-0009");
    assert.equal(row.checkout_id, null);
    assert.equal(row.license, first);
    await new Promise((r) => setTimeout(r, 1100));
    assert.equal((await (await restore(env, { key: KEY })).json()).license, first);
  });
  assert.equal(rows(env).length, 1);
});

test("restore: a later webhook for a restored order keeps the one token", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey()), () => restore(env, { key: KEY }));
  const first = rows(env)[0].license;
  await deliver(env, paidOrder({ id: "order-0009", checkout_id: "00000009-0000-4000-8000-000000000000" }));
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].license, first);
});

test("webhook: a full refund (status refunded) sets refunded_at", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  await deliver(env, orderEvent("order.refunded", { id: "order-0001", checkout_id: "00000001-0000-4000-8000-000000000000", status: "refunded" }));
  assert.ok(rows(env)[0].refunded_at);
});

test("webhook: a partial refund (status partially_refunded) keeps the license", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  const res = await deliver(env, orderEvent("order.refunded", { id: "order-0001", checkout_id: "00000001-0000-4000-8000-000000000000", status: "partially_refunded" }));
  assert.equal(res.status, 200);
  assert.equal(rows(env)[0].refunded_at, null);
  assert.equal((await call(env, "/chorus/license?checkout_id=00000001-0000-4000-8000-000000000000")).status, 200);
});

test("webhook: order.refunded with no status keeps the license", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  await deliver(env, orderEvent("order.refunded", { id: "order-0001", checkout_id: "00000001-0000-4000-8000-000000000000" }));
  assert.equal(rows(env)[0].refunded_at, null);
});

test("every license payload has exactly the keys v, features, order, issued, in that order", async () => {
  const { env, keys } = makeEnv();
  await deliver(env, paidOrder());
  const payload = await verifyToken(rows(env)[0].license, keys.publicRaw);
  assert.deepEqual(Object.keys(payload), ["v", "features", "order", "issued"]);
  assert.match(payload.issued, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
});

// ---- hardening round: Polar errors, refunds table, fallback guards, adoption ----

const C1 = "00000001-0000-4000-8000-000000000000";
const C5 = "00000005-0000-4000-8000-000000000000";
const succeededCheckout = (over = {}) => ({ status: "succeeded", organization_id: ORG_ID, product_id: PRODUCT_EXT, ...over });
const refundEvent = (id, checkout_id, status = "refunded") => orderEvent("order.refunded", { id, checkout_id, status });

test("polar: a 422 from validate is our error (502, logged with the status), never 'unknown key'", async () => {
  const { env } = makeEnv();
  const logs = await captureLogs(() =>
    withFetch(() => jsonResponse({ detail: [] }, 422), async () => {
      const res = await restore(env, { key: KEY });
      assert.equal(res.status, 502);
      assert.ok(!(await res.text()).includes(KEY));
    }),
  );
  assert.ok(logs.some((l) => l.includes("422")));
  assert.ok(!logs.join("\n").includes(KEY));
});

test("polar: any status other than 200 and 404 is logged; 404 is not", async () => {
  const { env } = makeEnv();
  const noisy = await captureLogs(() => withFetch(() => jsonResponse({}, 503), () => restore(env, { key: KEY })));
  assert.ok(noisy.some((l) => l.includes("503")));
  const quiet = await captureLogs(() => withFetch(() => jsonResponse({}, 404), () => restore(env, { key: KEY })));
  assert.equal(quiet.length, 0);
});

test("fallback: a missing POLAR_ACCESS_TOKEN is logged and answered 503", async () => {
  const { env } = makeEnv({ POLAR_ACCESS_TOKEN: undefined });
  const logs = await captureLogs(() =>
    withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
      assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 503);
      assert.equal(calls.length, 0);
    }),
  );
  assert.ok(logs.some((l) => l.includes("POLAR_ACCESS_TOKEN")));
});

test("refunds: a refund that arrives before the order.paid is remembered and the later paid issues nothing", async () => {
  const { env } = makeEnv();
  await deliver(env, refundEvent("order-0001", C1));
  assert.equal(env.DB.raw.prepare("SELECT * FROM refunds").all().length, 1);
  assert.equal((await deliver(env, paidOrder())).status, 200);
  assert.equal(rows(env).length, 0);
  assert.equal((await call(env, `/chorus/license?checkout_id=${C1}`)).status, 404);
});

test("refunds: a retried order.paid after a refund does not bring the license back", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  await deliver(env, refundEvent("order-0001", C1));
  await deliver(env, paidOrder(), { id: "msg_retry" });
  assert.ok(rows(env)[0].refunded_at);
  assert.equal((await call(env, `/chorus/license?checkout_id=${C1}`)).status, 404);
});

test("refunds: a partial refund writes nothing to the refunds table", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder());
  await deliver(env, refundEvent("order-0001", C1, "partially_refunded"));
  assert.equal(env.DB.raw.prepare("SELECT * FROM refunds").all().length, 0);
});

test("refunds: the checkout fallback refuses a refunded checkout without calling Polar", async () => {
  const { env } = makeEnv();
  await deliver(env, refundEvent("order-0001", C1));
  await withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${C1}&fallback=1`)).status, 404);
    assert.equal(calls.length, 0);
  });
  assert.equal(rows(env).length, 0);
});

test("refunds: restore refuses an order in the refunds table even with no license row", async () => {
  const { env } = makeEnv();
  await deliver(env, refundEvent("order-0009", C5));
  await withFetch(() => jsonResponse(grantedKey()), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 403);
  });
  assert.equal(rows(env).length, 0);
});

test("fallback: a checkout_id that is not a UUID is rejected everywhere", async () => {
  const { env } = makeEnv();
  for (const bad of ["checkout-0001", "1".repeat(36), "00000001-0000-4000-8000-00000000000g"]) {
    assert.equal((await call(env, `/chorus/license?checkout_id=${bad}&fallback=1`)).status, 400, bad);
    assert.equal((await call(env, `/chorus/success?checkout_id=${bad}`)).status, 400, bad);
  }
});

test("fallback: IPv6 clients share one rate-limit key per /64; IPv4 keeps its own", async () => {
  const limiter = recordingLimiter();
  const { env } = makeEnv({ RESTORE_LIMITER: limiter });
  const fromIp = (ip) => call(env, "/chorus/restore", { method: "POST", body: "{}", headers: { "CF-Connecting-IP": ip } });
  await fromIp("2001:db8:1:2:aaaa:bbbb:cccc:dddd");
  await fromIp("2001:db8:1:2:1111:2222:3333:4444");
  await fromIp("2001:db8:1:3::1");
  await fromIp("203.0.113.9");
  assert.equal(limiter.keys[0], limiter.keys[1]);
  assert.notEqual(limiter.keys[1], limiter.keys[2]);
  assert.ok(limiter.keys[3].endsWith("203.0.113.9"));
});

test("fallback: the global limiter, keyed 'global', is asked before Polar and a refusal stops the call", async () => {
  const global = recordingLimiter(false);
  const { env } = makeEnv({ FALLBACK_LIMITER: global });
  await withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
    const res = await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`);
    assert.equal(res.status, 429);
    assert.equal(calls.length, 0);
  });
  assert.deepEqual(global.keys, ["global"]);
  const open = recordingLimiter(true);
  const second = makeEnv({ FALLBACK_LIMITER: open });
  await withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
    assert.equal((await call(second.env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 200);
    assert.equal(calls.length, 2, "checkout + order lookup");
  });
});

test("fallback: an expired or unknown checkout is remembered for 60 s, so Polar is asked once", async () => {
  const { env } = makeEnv();
  await withCache(async (store) => {
    await withFetch(() => jsonResponse(succeededCheckout({ status: "expired" })), async (calls) => {
      for (let i = 0; i < 3; i++) assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
      assert.equal(calls.length, 1);
    });
    const [res] = store.values();
    assert.match(res.headers.get("cache-control"), /max-age=60/);
  });
  const other = makeEnv();
  await withCache(() =>
    withFetch(() => jsonResponse({}, 404), async (calls) => {
      for (let i = 0; i < 2; i++) assert.equal((await call(other.env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
      assert.equal(calls.length, 1, "unknown checkout cached too");
    }),
  );
});

test("fallback: a Polar failure is not cached, so the next poll asks again", async () => {
  const { env } = makeEnv();
  await withCache(() =>
    withFetch(() => jsonResponse({}, 500), async (calls) => {
      await captureLogs(async () => {
        for (let i = 0; i < 2; i++) await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`);
      });
      assert.equal(calls.length, 2);
    }),
  );
});

test("fallback: a checkout owned by another organization is refused and nothing is stored", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(succeededCheckout({ organization_id: "11111111-2222-4333-8444-555555555555" })), async () => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
  });
  assert.equal(rows(env).length, 0);
});

test("adoption: a webhook for a checkout that already has a fallback row renames the row and keeps its license", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(succeededCheckout()), () => call(env, `/chorus/license?checkout_id=${C1}&fallback=1`));
  const before = rows(env)[0];
  assert.equal(before.order_id, C1);
  await new Promise((r) => setTimeout(r, 1100));
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].order_id, "order-0001");
  assert.equal(rows(env)[0].license, before.license);
  // restore now finds that row and returns the same token
  await withFetch(() => jsonResponse(grantedKey({ order_id: "order-0001", order: { id: "order-0001", status: "paid", paid: true } })), async () => {
    assert.equal((await (await restore(env, { key: KEY })).json()).license, before.license);
  });
  assert.equal(rows(env).length, 1);
  // and a refund by order id revokes it
  await deliver(env, refundEvent("order-0001", C1));
  assert.equal((await call(env, `/chorus/license?checkout_id=${C1}`)).status, 404);
});

test("adoption: a webhook for an order that restore already stored attaches the checkout id", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ order_id: "order-0001", order: { id: "order-0001", status: "paid", paid: true } })), () => restore(env, { key: KEY }));
  const first = rows(env)[0].license;
  assert.equal(rows(env)[0].checkout_id, null);
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].checkout_id, C1);
  assert.equal((await (await call(env, `/chorus/license?checkout_id=${C1}`)).json()).license, first);
});

test("webhook: missing webhook-* headers are refused before the body is read", async () => {
  const { env } = makeEnv();
  const request = { method: "POST", url: "https://licenses.test/polar/webhook", headers: new Headers(), text() { throw new Error("body was read"); } };
  assert.equal((await worker.fetch(request, env)).status, 401);
});

test("success page: CSP forbids framing, and the activation scheme comes from ACTIVATE_SCHEME", async () => {
  const { env } = makeEnv({ ACTIVATE_SCHEME: "chorus-debug" });
  const res = await call(env, `/chorus/success?checkout_id=${C1}`);
  assert.match(res.headers.get("content-security-policy"), /frame-ancestors 'none'/);
  const html = await res.text();
  assert.match(html, /"chorus-debug"/);
  assert.doesNotMatch(html, /chorus:\/\/activate/);
});

// ---- third review ----

const MIXED = "ABCDEF01-2345-4678-89ab-CDEF01234567";
const MIXED_LOWER = MIXED.toLowerCase();
const CUSTOMER = "992fae2a-2a17-4b7a-8d9e-e287cf90131b";
const OTHER_CUSTOMER = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";

test("H1: an upper-case checkout id returns the stored lowercase row", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ checkout_id: MIXED_LOWER }));
  const res = await call(env, `/chorus/license?checkout_id=${MIXED}`);
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, rows(env)[0].license);
});

test("H1: an upper-case variant of a refunded checkout id is refused and mints nothing", async () => {
  const { env } = makeEnv();
  await deliver(env, refundEvent("order-0001", MIXED_LOWER));
  await withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${MIXED}&fallback=1`)).status, 404);
    assert.equal(calls.length, 0);
  });
  assert.equal(rows(env).length, 0);
});

test("H1: an upper-case variant of a revoked license stays revoked", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ checkout_id: MIXED_LOWER }));
  await deliver(env, refundEvent("order-0001", MIXED_LOWER));
  assert.equal((await call(env, `/chorus/license?checkout_id=${MIXED}`)).status, 404);
  await withFetch(() => jsonResponse(succeededCheckout()), async (calls) => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${MIXED}&fallback=1`)).status, 404);
    assert.equal(calls.length, 0);
  });
});

test("H1: the webhook stores checkout and order ids in lowercase", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ id: "ABCDEF01-0000-4000-8000-0000000000AA", checkout_id: MIXED }));
  const [row] = rows(env);
  assert.equal(row.checkout_id, MIXED_LOWER);
  assert.equal(row.order_id, "abcdef01-0000-4000-8000-0000000000aa");
  await deliver(env, refundEvent("ABCDEF01-0000-4000-8000-0000000000AA", MIXED));
  assert.ok(rows(env)[0].refunded_at);
  assert.equal(env.DB.raw.prepare("SELECT checkout_id FROM refunds").get().checkout_id, MIXED_LOWER);
});

test("H1: the success page accepts a mixed-case id and hands the page the lowercase one", async () => {
  const { env } = makeEnv();
  const html = await (await call(env, `/chorus/success?checkout_id=${MIXED}`)).text();
  assert.ok(html.includes(`"${MIXED_LOWER}"`));
  assert.ok(!html.includes(MIXED));
});

// H2: restore when Polar sends no order fields, and the Worker knows the purchase was refunded.
const fullRefund = (over = {}) => orderEvent("order.refunded", { id: "order-0001", customer_id: CUSTOMER, product_id: PRODUCT_EXT, checkout_id: C1, status: "refunded", ...over });
const noOrder = (over = {}) => grantedKey({ order: null, order_id: null, customer_id: CUSTOMER, ...over });

test("H2: a refund is remembered per customer and feature", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund());
  const row = env.DB.raw.prepare("SELECT * FROM refunds").get();
  assert.equal(row.customer_id, CUSTOMER);
  assert.equal(row.feature, "extensions");
});

test("H2: a granted key with no order fields cannot mint a token for a refunded purchase", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund());
  await withFetch(() => jsonResponse(noOrder()), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 403);
  });
  assert.equal(rows(env).length, 0);
});

test("H2: the same holds when the refund arrives after the key was already restored", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(noOrder()), async () => assert.equal((await restore(env, { key: KEY })).status, 200));
  await deliver(env, paidOrder());
  await deliver(env, fullRefund());
  await withFetch(() => jsonResponse(noOrder()), async () => assert.equal((await restore(env, { key: KEY })).status, 403));
});

test("H2: a key made after the customer's refund is a later purchase and restores before its order.paid lands", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund());
  const later = new Date(Date.now() + 60_000).toISOString();
  await withFetch(() => jsonResponse(noOrder({ created_at: later })), async () => {
    const res = await restore(env, { key: KEY });
    assert.equal(res.status, 200);
    assert.ok((await res.json()).license);
  });
});

test("H2: a key with no readable creation date is still refused after a refund", async () => {
  for (const created_at of [undefined, null, "not a date"]) {
    const { env } = makeEnv();
    await deliver(env, fullRefund());
    await withFetch(() => jsonResponse(noOrder({ created_at })), async () => {
      assert.equal((await restore(env, { key: KEY })).status, 403, String(created_at));
    });
  }
});

test("H2: another customer, or another feature, is not blocked", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund());
  await withFetch(() => jsonResponse(noOrder({ customer_id: OTHER_CUSTOMER })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 200);
  });
  await withFetch(() => jsonResponse(noOrder({ benefit_id: BENEFIT_ALL })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 200);
  });
});

test("H2: a partial refund does not block a no-order restore", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund({ status: "partially_refunded" }));
  await withFetch(() => jsonResponse(noOrder()), async () => assert.equal((await restore(env, { key: KEY })).status, 200));
});

test("H2: when Polar does name the order, only that order's refund counts", async () => {
  const { env } = makeEnv();
  await deliver(env, fullRefund({ id: "order-0001" }));
  await withFetch(() => jsonResponse(grantedKey({ customer_id: CUSTOMER, order_id: "order-0042", order: { id: "order-0042", status: "paid", paid: true } })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 200);
  });
});

// M1
test("M1: restore accepts paid and partially_refunded orders and refuses every other status", async () => {
  for (const [status, expected] of [["paid", 200], ["partially_refunded", 200], ["refunded", 403], ["pending", 403], ["draft", 403], ["void", 403]]) {
    const { env } = makeEnv();
    await withFetch(() => jsonResponse(grantedKey({ order: { id: "order-0050", status, paid: status !== "pending" && status !== "draft" } })), async () => {
      assert.equal((await restore(env, { key: KEY })).status, expected, status);
    });
  }
});

// M3
test("M3: an overall restore limiter keyed 'global' runs before Polar and a refusal stops the call", async () => {
  const global = recordingLimiter(false);
  const { env } = makeEnv({ RESTORE_GLOBAL_LIMITER: global });
  await withFetch(() => jsonResponse(grantedKey()), async (calls) => {
    assert.equal((await restore(env, { key: KEY })).status, 429);
    assert.equal(calls.length, 0);
  });
  assert.deepEqual(global.keys, ["global"]);
});

// M4
test("M4: every Polar fetch has an 8 s timeout; a timeout is a logged 502 and is not cached", async () => {
  const seen = [];
  const real = AbortSignal.timeout;
  AbortSignal.timeout = (ms) => { seen.push(ms); return real.call(AbortSignal, 15); };
  const hang = (_url, init) => new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(init.signal.reason)));
  try {
    const { env } = makeEnv();
    const logs = await captureLogs(async () => {
      await withFetch(hang, async () => assert.equal((await restore(env, { key: KEY })).status, 502));
      await withCache(() =>
        withFetch(hang, async (calls) => {
          for (let i = 0; i < 2; i++) assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 502);
          assert.equal(calls.length, 2, "a timeout is not cached");
        }),
      );
    });
    assert.ok(logs.some((l) => l.includes("polar validate")));
    assert.ok(logs.some((l) => l.includes("polar checkout")));
  } finally {
    AbortSignal.timeout = real;
  }
  assert.ok(seen.length >= 3);
  assert.ok(seen.every((ms) => ms === 8000), `timeouts were ${seen}`);
});

// M5
test("M5: open and confirmed checkouts are never cached; expired, failed, unknown and other-org ones are", async () => {
  const cases = [
    ["open", () => jsonResponse(succeededCheckout({ status: "open" })), 2],
    ["confirmed", () => jsonResponse(succeededCheckout({ status: "confirmed" })), 2],
    ["expired", () => jsonResponse(succeededCheckout({ status: "expired" })), 1],
    ["failed", () => jsonResponse(succeededCheckout({ status: "failed" })), 1],
    ["unknown", () => jsonResponse({}, 404), 1],
    ["other org", () => jsonResponse(succeededCheckout({ organization_id: "11111111-2222-4333-8444-555555555555" })), 1],
  ];
  for (const [name, handler, expectedCalls] of cases) {
    const { env } = makeEnv();
    await withCache(() =>
      withFetch(handler, async (calls) => {
        for (let i = 0; i < 2; i++) assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404, name);
        assert.equal(calls.length, expectedCalls, name);
      }),
    );
  }
});

// L2: the fallback checks the order, through orders:read
const polarRoutes = ({ checkout = succeededCheckout(), orders = [], ordersStatus = 200 }) => (url) =>
  url.includes("/v1/orders/")
    ? ordersStatus === 200
      ? jsonResponse({ items: orders, pagination: { total_count: orders.length, max_page: 1 } })
      : jsonResponse({}, ordersStatus)
    : jsonResponse(checkout);

test("L2: the fallback asks Polar for the checkout's order (orders:read) and signs with that order id", async () => {
  const { env, keys } = makeEnv();
  await withFetch(polarRoutes({ orders: [{ id: "ABCDEF01-0000-4000-8000-0000000000AA", checkout_id: C5, status: "paid" }] }), async (calls) => {
    const res = await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`);
    assert.equal(res.status, 200);
    const orderCall = calls.find((c) => c.url.includes("/v1/orders/"));
    assert.ok(orderCall.url.includes(`checkout_id=${C5}`));
    assert.equal(orderCall.init.headers.authorization, "Bearer polar_oat_test");
    assert.equal(orderCall.init.headers["Polar-Version"], "2027-01");
    const payload = await verifyToken((await res.json()).license, keys.publicRaw);
    assert.equal(payload.order, "abcdef01-0000-4000-8000-0000000000aa");
  });
  assert.equal(rows(env)[0].order_id, "abcdef01-0000-4000-8000-0000000000aa");
  assert.equal(rows(env)[0].checkout_id, C5);
});

test("L2: a refunded order behind the checkout is refused, recorded, and nothing is signed", async () => {
  const { env } = makeEnv();
  await withFetch(polarRoutes({ orders: [{ id: "order-0777", checkout_id: C5, status: "refunded" }] }), async () => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
  });
  assert.equal(rows(env).length, 0);
  assert.equal(env.DB.raw.prepare("SELECT order_id FROM refunds").get().order_id, "order-0777");
});

test("L2: an order that is not paid is refused and not cached", async () => {
  const { env } = makeEnv();
  await withCache(() =>
    withFetch(polarRoutes({ orders: [{ id: "order-0778", checkout_id: C5, status: "pending" }] }), async (calls) => {
      for (let i = 0; i < 2; i++) assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
      assert.equal(calls.filter((c) => c.url.includes("/v1/checkouts/")).length, 2);
    }),
  );
  assert.equal(rows(env).length, 0);
});

test("L2: when the order lookup fails the fallback signs nothing (502)", async () => {
  const { env } = makeEnv();
  await captureLogs(() =>
    withFetch(polarRoutes({ ordersStatus: 500 }), async () => {
      assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 502);
    }),
  );
  assert.equal(rows(env).length, 0);
});

// L3
test("L3: restore refuses a key that belongs to another organization", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ organization_id: "11111111-2222-4333-8444-555555555555" })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404);
  });
  await withFetch(() => jsonResponse(grantedKey({ organization_id: undefined })), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404, "missing organization_id fails closed");
  });
  assert.equal(rows(env).length, 0);
});

// L4
test("L4: an unknown product on order.paid is logged with console.error", async () => {
  const { env } = makeEnv();
  const original = console.error;
  const errors = [];
  console.error = (...a) => errors.push(a.join(" "));
  const originalLog = console.log;
  console.log = () => {};
  try {
    await deliver(env, paidOrder({ product_id: "some-other-product" }));
  } finally {
    console.error = original;
    console.log = originalLog;
  }
  assert.ok(errors.some((l) => l.includes("some-other-product")));
});

test("L4: the product id is read from data.product.id when data.product_id is absent", async () => {
  const { env } = makeEnv();
  await deliver(env, paidOrder({ product_id: undefined, product: { id: PRODUCT_EXT } }));
  assert.equal(rows(env).length, 1);
});

// L5
test("L5: when the webhook's insert is ignored because a fallback row appeared meanwhile, adoption runs again", async () => {
  const { env } = makeEnv();
  const raw = env.DB.raw;
  const realPrepare = env.DB.prepare.bind(env.DB);
  let injected = false;
  env.DB.prepare = (sql) => {
    if (!injected && sql.startsWith("INSERT OR IGNORE INTO licenses")) {
      injected = true;
      raw.prepare("INSERT INTO licenses (order_id, checkout_id, feature, license, created_at) VALUES (?, ?, 'extensions', 'FALLBACK-TOKEN', '2026-12-06T18:00:00Z')").run(C1, C1);
    }
    return realPrepare(sql);
  };
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].order_id, "order-0001");
  assert.equal(rows(env)[0].license, "FALLBACK-TOKEN", "the earlier license is kept");
});

// L6
const hookHeaders = () => new Headers(signedWebhook("{}").headers);
test("L6: a webhook whose content-length is over 64 KB is refused before the body is read", async () => {
  const { env } = makeEnv();
  const headers = hookHeaders();
  headers.set("content-length", String(64 * 1024 + 1));
  const request = { method: "POST", url: "https://licenses.test/polar/webhook", headers, text() { throw new Error("body was read"); } };
  assert.equal((await worker.fetch(request, env)).status, 413);
});

test("L6: a streamed body with no content-length stops being read at the cap", async () => {
  const { env } = makeEnv();
  let pulled = 0;
  const body = new ReadableStream({ pull(controller) { pulled += 1; controller.enqueue(new Uint8Array(1024).fill(65)); } });
  const request = new Request("https://licenses.test/polar/webhook", { method: "POST", body, duplex: "half", headers: hookHeaders() });
  assert.equal((await worker.fetch(request, env)).status, 413);
  assert.ok(pulled < 100, `pulled ${pulled} chunks`);
});

test("L6: restore refuses an oversized body the same way", async () => {
  const { env } = makeEnv();
  const headers = new Headers({ "content-length": "70000" });
  const request = { method: "POST", url: "https://licenses.test/chorus/restore", headers, text() { throw new Error("body was read"); } };
  assert.equal((await worker.fetch(request, env)).status, 413);
});

// ---- fourth review ----

const C2 = "00000002-0000-4000-8000-000000000000";
const paidFor = (id, checkout_id, over = {}) => paidOrder({ id, checkout_id, ...over });
const seedRow = (env, { order_id, checkout_id = null, license, created_at, customer_id = null, feature = "extensions", refunded_at = null }) =>
  env.DB.raw
    .prepare("INSERT INTO licenses (order_id, checkout_id, feature, license, created_at, refunded_at, customer_id) VALUES (?, ?, ?, ?, ?, ?, ?)")
    .run(order_id, checkout_id, feature, license, created_at, refunded_at, customer_id);
const restoreNoOrder = async (env, over = {}) => withFetch(() => jsonResponse(noOrder(over)), () => restore(env, { key: KEY }));

test("R1: two paid orders, one refunded in full: the no-order restore returns the live order's token", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0001", C1));
  await deliver(env, paidFor("order-0002", C2));
  await deliver(env, fullRefund({ id: "order-0002", checkout_id: C2 }));
  const live = rows(env).find((r) => r.order_id === "order-0001");
  const res = await restoreNoOrder(env);
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, live.license);
  assert.equal(rows(env).length, 2, "nothing new is signed or stored");
});

test("R1: refund, then buy again: the no-order restore returns the new order's token", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0001", C1));
  await deliver(env, fullRefund({ id: "order-0001", checkout_id: C1 }));
  await deliver(env, paidFor("order-0002", C2));
  const res = await restoreNoOrder(env);
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, rows(env).find((r) => r.order_id === "order-0002").license);
});

test("R1: a refund and no live order still gets 403", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0001", C1));
  await deliver(env, fullRefund({ id: "order-0001", checkout_id: C1 }));
  assert.equal((await restoreNoOrder(env)).status, 403);
  assert.equal(rows(env).length, 1);
});

test("R1: a live 'all' license covers a refunded single feature", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0003", C2, { product_id: PRODUCT_ALL }));
  await deliver(env, fullRefund({ id: "order-0001", checkout_id: C1 }));
  const res = await restoreNoOrder(env);
  assert.equal(res.status, 200);
  assert.equal((await res.json()).license, rows(env)[0].license);
});

test("R1: another customer's live license does not help", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0002", C2, { customer_id: OTHER_CUSTOMER }));
  await deliver(env, fullRefund());
  assert.equal((await restoreNoOrder(env)).status, 403);
});

test("R1: a license filed under key:<id> is not a live purchase for this rule", async () => {
  const { env } = makeEnv();
  await restoreNoOrder(env); // files key:<id> for the customer
  await deliver(env, fullRefund());
  assert.equal((await restoreNoOrder(env)).status, 403);
});

test("R1: the customer id is stored on rows made by the webhook, by restore and by the fallback", async () => {
  const { env } = makeEnv();
  await deliver(env, paidFor("order-0001", C1));
  await restoreNoOrder(env, { benefit_id: BENEFIT_ALL });
  await withFetch(polarRoutes({ checkout: succeededCheckout({ customer_id: CUSTOMER }) }), () => call(env, `/chorus/license?checkout_id=${C5}&fallback=1`));
  const all = rows(env);
  assert.equal(all.length, 3);
  assert.ok(all.every((r) => r.customer_id === CUSTOMER), JSON.stringify(all.map((r) => r.customer_id)));
});

test("R2: an order list that returns another checkout's order does not key the row by that order", async () => {
  const { env } = makeEnv();
  const logs = await captureLogs(() =>
    withFetch(polarRoutes({ orders: [{ id: "order-0999", checkout_id: C1, status: "paid" }] }), async () => {
      assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 200);
    }),
  );
  assert.equal(rows(env)[0].order_id, C5);
  assert.ok(logs.some((l) => l.includes("orders")), "the mismatch is logged");
});

test("R2: an order with no checkout_id field counts as no order; a matching one in another case is accepted", async () => {
  const a = makeEnv();
  await captureLogs(() =>
    withFetch(polarRoutes({ orders: [{ id: "order-0998", status: "paid" }] }), () => call(a.env, `/chorus/license?checkout_id=${C5}&fallback=1`)),
  );
  assert.equal(rows(a.env)[0].order_id, C5);
  const b = makeEnv();
  await withFetch(polarRoutes({ orders: [{ id: "order-0997", checkout_id: "AAAAAAAA-0000-4000-8000-000000000000", status: "paid" }] }), () =>
    call(b.env, "/chorus/license?checkout_id=aaaaaaaa-0000-4000-8000-000000000000&fallback=1"),
  );
  assert.equal(rows(b.env)[0].order_id, "order-0997");
});

test("R3: a full refund with no customer id or no known product is logged", async () => {
  const { env } = makeEnv();
  const noCustomer = await captureLogs(() => deliver(env, fullRefund({ id: "order-0010", customer_id: undefined })));
  assert.ok(noCustomer.some((l) => l.includes("order.refunded") && l.includes("customer")));
  const noProduct = await captureLogs(() => deliver(env, fullRefund({ id: "order-0011", product_id: "some-other-product" })));
  assert.ok(noProduct.some((l) => l.includes("order.refunded") && l.includes("product")));
  const complete = await captureLogs(() => deliver(env, fullRefund({ id: "order-0012" })));
  assert.equal(complete.length, 0);
});

test("R3: a later, more complete refund fills the nulls; a later empty one erases nothing", async () => {
  const { env } = makeEnv();
  const refund = () => env.DB.raw.prepare("SELECT * FROM refunds WHERE order_id = 'order-0001'").get();
  await captureLogs(() => deliver(env, orderEvent("order.refunded", { id: "order-0001", status: "refunded" })));
  assert.equal(refund().customer_id, null);
  assert.equal(refund().checkout_id, null);
  const first = refund().refunded_at;
  await deliver(env, fullRefund());
  assert.equal(refund().customer_id, CUSTOMER);
  assert.equal(refund().feature, "extensions");
  assert.equal(refund().checkout_id, C1);
  assert.equal(refund().refunded_at, first, "the first refund time stays");
  await captureLogs(() => deliver(env, orderEvent("order.refunded", { id: "order-0001", status: "refunded" })));
  assert.equal(refund().customer_id, CUSTOMER);
  assert.equal(refund().feature, "extensions");
  assert.equal(env.DB.raw.prepare("SELECT * FROM refunds").all().length, 1);
});

test("R4: when the checkout lookup misses but Polar names an order we already hold, return that row and attach the checkout id", async () => {
  const { env } = makeEnv();
  await withFetch(() => jsonResponse(grantedKey({ order_id: "order-0042", order: { id: "order-0042", status: "paid", paid: true } })), () => restore(env, { key: KEY }));
  const stored = rows(env)[0];
  assert.equal(stored.checkout_id, null);
  await new Promise((r) => setTimeout(r, 1100));
  await withFetch(polarRoutes({ orders: [{ id: "order-0042", checkout_id: C5, status: "paid" }] }), async () => {
    const res = await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`);
    assert.equal(res.status, 200);
    assert.equal((await res.json()).license, stored.license, "no second token");
  });
  assert.equal(rows(env).length, 1);
  assert.equal(rows(env)[0].checkout_id, C5);
});

test("R4: the same held row, refunded, is refused rather than re-signed", async () => {
  const { env } = makeEnv();
  seedRow(env, { order_id: "order-0042", license: "HELD", created_at: "2026-12-06T18:00:00Z", refunded_at: "2026-12-06T19:00:00Z" });
  await withFetch(polarRoutes({ orders: [{ id: "order-0042", checkout_id: C5, status: "paid" }] }), async () => {
    assert.equal((await call(env, `/chorus/license?checkout_id=${C5}&fallback=1`)).status, 404);
  });
  assert.equal(rows(env).length, 1);
});

test("R4: order.paid with a row under the order id and another under the checkout id keeps the earlier token and drops the other", async () => {
  const { env } = makeEnv();
  seedRow(env, { order_id: C1, checkout_id: C1, license: "FALLBACK-EARLY", created_at: "2026-12-06T18:00:00Z" });
  seedRow(env, { order_id: "order-0001", license: "RESTORED-LATE", created_at: "2026-12-06T18:05:00Z" });
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.deepEqual([rows(env)[0].order_id, rows(env)[0].checkout_id, rows(env)[0].license], ["order-0001", C1, "FALLBACK-EARLY"]);
});

test("R4: when the order-id row is the earlier one, it wins and gets the checkout id", async () => {
  const { env } = makeEnv();
  seedRow(env, { order_id: "order-0001", license: "RESTORED-EARLY", created_at: "2026-12-06T18:00:00Z" });
  seedRow(env, { order_id: C1, checkout_id: C1, license: "FALLBACK-LATE", created_at: "2026-12-06T18:05:00Z" });
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.deepEqual([rows(env)[0].order_id, rows(env)[0].checkout_id, rows(env)[0].license], ["order-0001", C1, "RESTORED-EARLY"]);
});

test("R4: a merge keeps a refund recorded on either row", async () => {
  const { env } = makeEnv();
  seedRow(env, { order_id: C1, checkout_id: C1, license: "FALLBACK-EARLY", created_at: "2026-12-06T18:00:00Z" });
  seedRow(env, { order_id: "order-0001", license: "RESTORED-LATE", created_at: "2026-12-06T18:05:00Z", refunded_at: "2026-12-06T19:00:00Z" });
  await deliver(env, paidOrder());
  assert.equal(rows(env).length, 1);
  assert.ok(rows(env)[0].refunded_at);
});

// ---- routing ----

test("unknown paths are 404 and wrong methods are 405", async () => {
  const { env } = makeEnv();
  assert.equal((await call(env, "/")).status, 404);
  assert.equal((await call(env, "/polar/webhook")).status, 405);
  assert.equal((await call(env, "/chorus/restore")).status, 405);
});

// ---- review fixes, 2026-12-06 ----

const revokedOrders = async (env, keys) =>
  (await verifyToken((await (await call(env, "/chorus/revoked")).json()).list, keys.publicRaw, "CHORUSREVOKED1")).orders;

test("restore: a refund Polar reports but the webhook never delivered goes on the list", async () => {
  const { env, keys } = makeEnv();
  const refunded = grantedKey({ order: { ...grantedKey().order, status: "refunded" } });
  await withFetch(() => jsonResponse(refunded), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 403);
  });
  assert.deepEqual(await revokedOrders(env, keys), ["order-0009"]);
});

test("restore: a refunded order whose key Polar revoked is listed too, and refused as refunded", async () => {
  const { env, keys } = makeEnv();
  const revoked = grantedKey({ status: "revoked", order: { ...grantedKey().order, status: "refunded" } });
  await withFetch(() => jsonResponse(revoked), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 403);
  });
  assert.deepEqual(await revokedOrders(env, keys), ["order-0009"]);
});

test("restore: a refunded order from another organization is never recorded", async () => {
  const { env, keys } = makeEnv();
  const foreign = grantedKey({ organization_id: "other-org", order: { ...grantedKey().order, status: "refunded" } });
  await withFetch(() => jsonResponse(foreign), async () => {
    assert.equal((await restore(env, { key: KEY })).status, 404);
  });
  assert.deepEqual(await revokedOrders(env, keys), []);
});

test("GET /chorus/license refuses a row whose order is refunded but was not marked (paid/refunded race)", async () => {
  const { env } = makeEnv();
  // The refund landed first and found no row to mark; the late order.paid then wrote one.
  env.DB.raw.prepare("INSERT INTO refunds (order_id, checkout_id, refunded_at) VALUES (?, ?, ?)").run("race-order", null, "2026-12-06T18:00:00Z");
  env.DB.raw
    .prepare("INSERT INTO licenses (order_id, checkout_id, feature, license, created_at, refunded_at) VALUES (?, ?, ?, ?, ?, NULL)")
    .run("race-order", "0000000a-0000-4000-8000-000000000000", "extensions", "CHORUS1.x.y", "2026-12-06T18:00:01Z");
  assert.equal((await call(env, "/chorus/license?checkout_id=0000000a-0000-4000-8000-000000000000")).status, 404);
});

test("the cached list is kept per host, so the sandbox and production Workers never serve each other's", async () => {
  const { env } = makeEnv();
  await withCache(async (store) => {
    await worker.fetch(new Request("https://licenses.test/chorus/revoked"), env);
    await worker.fetch(new Request("https://licenses-sandbox.test/chorus/revoked"), env);
    assert.equal(store.size, 2);
  });
});

test("restore: a burst gets a sentence the app can show, not a bare code word", async () => {
  const { env } = makeEnv();
  env.RESTORE_LIMITER = fakeLimiter(0);
  const body = await (await restore(env, { key: KEY })).json();
  assert.match(body.error, /^[A-Z].*\.$/);
});
