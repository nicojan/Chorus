// Chorus Plus license Worker. Routes and token format: docs/internal/PLUS-LICENSE.md.

import { readBody, MAX_BODY_BYTES } from "./body.js";
import { loadConfig, isUuid } from "./config.js";
import { allowed, clientKey } from "./limits.js";
import { isKnownMiss, rememberMiss } from "./negative-cache.js";
import { formatIssued, signLicense, signRevocations } from "./token.js";
import { verifyWebhook } from "./webhook.js";
import { getCheckout, getOrderForCheckout, validateLicenseKey } from "./polar.js";
import {
  adoptExisting,
  attachCheckout,
  findByCheckout,
  findByOrder,
  findLiveForCustomer,
  insertLicense,
  isRefunded,
  isRefundedForCustomer,
  recordRefund,
  refundedIds,
} from "./store.js";
import { successPage } from "./success-page.js";

const FEATURE_ID = /^[A-Za-z]{1,32}$/;
const LICENSE_KEY = /^[A-Za-z0-9-]{8,128}$/;
const MAX_RESTORE_BODY = 1024;
const REFUSED = "That order was refunded or is not paid.";
const SLOW_DOWN = "Too many tries. Wait a minute, then try again.";
// Order statuses that still count as a purchase. A partial refund keeps the license.
const LIVE_ORDER = new Set(["paid", "partially_refunded"]);
// Checkout states that cannot change, so a miss is safe to remember.
const FINAL_FAILED = new Set(["expired", "failed"]);

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });

const text = (body, status) =>
  new Response(body, { status, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } });

// Ids from Polar are UUIDs; D1 compares text exactly, so store and compare lowercase.
const lower = (value) => (typeof value === "string" && value !== "" ? value.toLowerCase() : null);

function lookup(map, key) {
  return typeof key === "string" && Object.hasOwn(map, key) ? map[key] : null;
}

const nowIso = () => formatIssued(new Date());

function issue(env, { feature, order }) {
  return signLicense(env.LICENSE_SIGNING_KEY, { features: [feature], order, issued: nowIso() });
}

const clientAddress = (request) => clientKey(request.headers.get("CF-Connecting-IP"));

// ---- POST /polar/webhook ----

async function handleWebhook(request, env, cfg) {
  const { headers } = request;
  // Refuse before reading the body when Polar's headers are not there.
  if (!headers.get("webhook-id") || !headers.get("webhook-timestamp") || !headers.get("webhook-signature")) {
    return text("bad signature", 401);
  }
  const body = await readBody(request, MAX_BODY_BYTES);
  if (body === null) return text("too large", 413);
  if (!(await verifyWebhook({ secret: cfg.webhookSecret, headers, body }))) return text("bad signature", 401);

  let event;
  try {
    event = JSON.parse(body);
  } catch {
    return text("bad json", 400);
  }
  const order = event?.data ?? {};
  const orderId = lower(order.id);
  const checkoutId = lower(order.checkout_id);

  if (event?.type === "order.paid") {
    await onOrderPaid(env, cfg, { order, orderId, checkoutId });
  } else if (event?.type === "order.refunded") {
    // Only a full refund revokes. "partially_refunded" keeps the license.
    if (!orderId) console.error("order.refunded without an order id");
    else if (order.status === "refunded") {
      const customerId = lower(order.customer_id ?? order.customer?.id);
      const feature = lookup(cfg.products, order.product_id ?? order.product?.id);
      const missing = [customerId ? null : "a customer id", feature ? null : "a known product"].filter(Boolean);
      if (missing.length > 0) console.error(`order.refunded for ${orderId} has no ${missing.join(" and no ")}: Restore cannot match it by customer`);
      await recordRefund(env.DB, { orderId, checkoutId, customerId, feature, at: nowIso() });
    }
  }
  return text("ok", 200);
}

async function onOrderPaid(env, cfg, { order, orderId, checkoutId }) {
  const productId = order.product_id ?? order.product?.id;
  const feature = lookup(cfg.products, productId);
  if (!orderId) return console.error("order.paid without an order id: no license issued");
  if (!feature) return console.error(`order.paid for unknown product ${String(productId).slice(0, 64)}: no license issued`);
  if (await isRefunded(env.DB, { orderId, checkoutId })) {
    return console.log(`order.paid for refunded order ${orderId}: no license issued`);
  }
  const customerId = lower(order.customer_id ?? order.customer?.id);
  if (await adoptExisting(env.DB, { orderId, checkoutId, customerId })) return;
  const license = await issue(env, { feature, order: orderId });
  const written = await insertLicense(env.DB, {
    orderId,
    checkoutId,
    feature,
    license,
    customerId,
    createdAt: nowIso(),
    refundedAt: order.status === "refunded" ? nowIso() : null,
  });
  // Nothing written: a fallback row for this checkout appeared since the check above.
  if (written === 0) await adoptExisting(env.DB, { orderId, checkoutId, customerId });
}

// ---- GET /chorus/license ----

// Last resort when the webhook has not landed: ask Polar about the checkout.
// Returns a license row, or a Response to send instead.
async function licenseFromPolar(request, env, cfg, checkoutId) {
  if (!(await allowed(env, "RESTORE_LIMITER", `fallback:${clientAddress(request)}`))) return json({ error: SLOW_DOWN }, 429);
  if (await isRefunded(env.DB, { checkoutId })) return json({ error: "not found" }, 404);
  if (await isKnownMiss(checkoutId)) return json({ error: "not found" }, 404);
  if (!env.POLAR_ACCESS_TOKEN) {
    console.error("config: POLAR_ACCESS_TOKEN is not set: the checkout fallback is off");
    return json({ error: "unavailable" }, 503);
  }
  if (!(await allowed(env, "FALLBACK_LIMITER", "global"))) return json({ error: SLOW_DOWN }, 429);

  const result = await getCheckout(env, checkoutId);
  if (result.error) return json({ error: "Polar did not answer. Try again later." }, 502);
  if (result.missing) return missed(checkoutId);
  const checkout = result.checkout;
  if (lower(checkout.organizationId) !== lower(env.POLAR_ORGANIZATION_ID)) return missed(checkoutId);
  if (FINAL_FAILED.has(checkout.status)) return missed(checkoutId);
  // Open and confirmed checkouts may still pay, so they are never remembered.
  if (checkout.status !== "succeeded") return json({ error: "not found" }, 404);
  const feature = lookup(cfg.products, checkout.productId);
  if (!feature) return json({ error: "not found" }, 404);

  const found = await getOrderForCheckout(env, checkoutId);
  if (found.error) return json({ error: "Polar did not answer. Try again later." }, 502);
  let orderId = checkoutId;
  if (found.order) {
    const polarOrderId = lower(found.order.id);
    if (found.order.status === "refunded") {
      await recordRefund(env.DB, {
        orderId: polarOrderId,
        checkoutId,
        customerId: lower(checkout.customerId),
        feature,
        at: nowIso(),
      });
      return json({ error: "not found" }, 404);
    }
    if (!LIVE_ORDER.has(found.order.status) || (await isRefunded(env.DB, { orderId: polarOrderId }))) {
      return json({ error: "not found" }, 404);
    }
    // The order may already hold a row (Restore made one): return it, never sign a second token.
    const held = await findByOrder(env.DB, polarOrderId);
    if (held) {
      if (held.checkout_id && held.checkout_id !== checkoutId) return json({ error: "not found" }, 404);
      await attachCheckout(env.DB, { orderId: polarOrderId, checkoutId });
      return findByOrder(env.DB, polarOrderId);
    }
    orderId = polarOrderId;
  }
  const license = await issue(env, { feature, order: orderId });
  await insertLicense(env.DB, { orderId, checkoutId, feature, license, customerId: lower(checkout.customerId), createdAt: nowIso() });
  // If the webhook won the race, its row is the one to return.
  return findByCheckout(env.DB, checkoutId);
}

async function missed(checkoutId) {
  await rememberMiss(checkoutId);
  return json({ error: "not found" }, 404);
}

async function handleLicense(url, request, env, cfg) {
  const asked = url.searchParams.get("checkout_id") ?? "";
  if (!isUuid(asked)) return json({ error: "bad checkout_id" }, 400);
  const checkoutId = asked.toLowerCase();

  let row = await findByCheckout(env.DB, checkoutId);
  if (!row && url.searchParams.get("fallback") === "1") {
    const result = await licenseFromPolar(request, env, cfg, checkoutId);
    if (result instanceof Response) return result;
    row = result;
  }
  if (!row || row.refunded_at) return json({ error: "not found" }, 404);
  // A refund can land before its order.paid, find no row to mark, and leave the
  // row that order.paid then writes unmarked. The refunds table still knows.
  if (await isRefunded(env.DB, { orderId: row.order_id, checkoutId: row.checkout_id })) return json({ error: "not found" }, 404);
  return json({ license: row.license });
}

// ---- POST /chorus/restore ----

function parseRestoreKey(raw) {
  try {
    const key = JSON.parse(raw)?.key;
    return typeof key === "string" && LICENSE_KEY.test(key) ? key : null;
  } catch {
    return null;
  }
}

async function handleRestore(request, env, cfg) {
  if (!(await allowed(env, "RESTORE_LIMITER", `restore:${clientAddress(request)}`))) return json({ error: SLOW_DOWN }, 429);
  const raw = await readBody(request, MAX_RESTORE_BODY);
  if (raw === null) return json({ error: "That is not a license key." }, 413);
  const key = parseRestoreKey(raw);
  if (!key) return json({ error: "That is not a license key." }, 400);
  // Polar's validate endpoint allows 3 requests a second; keep well under it.
  if (!(await allowed(env, "RESTORE_GLOBAL_LIMITER", "global"))) return json({ error: SLOW_DOWN }, 429);

  const result = await validateLicenseKey(env, key);
  if (result.error) return json({ error: "Polar did not answer. Try again later." }, 502);
  const data = result.data;
  if (!result.found || lower(data.organization_id) !== lower(env.POLAR_ORGANIZATION_ID)) return json({ error: "Polar does not know that key." }, 404);

  const feature = lookup(cfg.benefits, data.benefit_id);
  // Polar says the order was refunded. Record it, so the list names it even if
  // the order.refunded webhook never arrived. Polar revokes the key on a refund
  // by default, so this comes before the "granted" check.
  const refundedId = data.order?.status === "refunded" ? lower(data.order.id) ?? lower(data.order_id) : null;
  if (refundedId) {
    await recordRefund(env.DB, { orderId: refundedId, checkoutId: lower(data.order.checkout_id), customerId: lower(data.customer_id), feature, at: nowIso() });
    return json({ error: REFUSED }, 403);
  }
  if (data.status !== "granted") return json({ error: "Polar does not know that key." }, 404);
  if (!feature) return json({ error: "That key is not for Chorus Plus." }, 404);

  // When Polar names an order, it must still count as a purchase. With no order,
  // the key's own "granted" status is what vouches for it.
  const order = data.order;
  if (order && !LIVE_ORDER.has(order.status)) return json({ error: REFUSED }, 403);

  let orderId = lower(order?.id) ?? lower(data.order_id);
  if (!orderId) {
    // Polar named no order, so a refund cannot be matched by order id. A key stays
    // granted after a refund unless the refund revoked its benefits, so match on
    // who bought which feature.
    // If the customer still holds a live license for the feature (another order, or
    // a later purchase), that is the answer; with none, refuse.
    // A key made after every such refund comes from a later purchase whose
    // order.paid has not landed yet, so it signs below under key:<id>.
    const customerId = lower(data.customer_id);
    const keyCreatedAt = typeof data.created_at === "string" ? data.created_at : null;
    if (await isRefundedForCustomer(env.DB, { customerId, feature, keyCreatedAt })) {
      const live = await findLiveForCustomer(env.DB, { customerId, feature });
      return live ? json({ license: live.license }) : json({ error: REFUSED }, 403);
    }
    orderId = lower(data.id) ? `key:${lower(data.id)}` : null;
  }
  if (!orderId) {
    console.error("restore: Polar returned neither an order id nor a license key id");
    return json({ error: "Polar did not answer. Try again later." }, 502);
  }
  if (await isRefunded(env.DB, { orderId })) return json({ error: REFUSED }, 403);

  // One purchase, one token: reuse what is stored; sign only when there is no row.
  const stored = await findByOrder(env.DB, orderId);
  if (stored?.refunded_at) return json({ error: REFUSED }, 403);
  if (stored) return json({ license: stored.license });

  const license = await issue(env, { feature, order: orderId });
  await insertLicense(env.DB, { orderId, checkoutId: null, feature, license, customerId: lower(data.customer_id), createdAt: nowIso() });
  // If a webhook stored the order in the meantime, its row wins.
  const winner = await findByOrder(env.DB, orderId);
  return json({ license: winner?.license ?? license });
}

// ---- GET /chorus/revoked ----

// The signed list of refunded orders. An app that holds a license fetches it
// about once a day and stops using a license whose order is on it. The app
// sends nothing; the same list goes to everyone. Cached for five minutes, so
// many apps asking at once cost one D1 query.
const REVOKED_SECONDS = 300;
// Keyed by host: the sandbox and production Workers sit on one zone, and each
// must serve only the list its own key signed.
const revokedCacheKey = (host) => new Request(`https://revoked-cache.invalid/${host}/chorus/revoked`);

async function handleRevoked(url, env) {
  const cache = globalThis.caches?.default ?? null;
  const cacheKey = revokedCacheKey(url.hostname);
  try {
    const hit = await cache?.match(cacheKey);
    if (hit) return hit;
  } catch {
    // a cache failure costs one query
  }
  const list = await signRevocations(env.LICENSE_SIGNING_KEY, { orders: await refundedIds(env.DB), issued: nowIso() });
  const response = new Response(JSON.stringify({ list }), {
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": `public, max-age=${REVOKED_SECONDS}` },
  });
  try {
    await cache?.put(cacheKey, response.clone());
  } catch {
    // as above
  }
  return response;
}

// ---- GET /chorus/buy/<feature>, GET /chorus/success ----

function handleBuy(url, cfg) {
  let feature = "";
  try {
    feature = decodeURIComponent(url.pathname.slice("/chorus/buy/".length));
  } catch {
    return text("not found", 404);
  }
  const link = FEATURE_ID.test(feature) ? lookup(cfg.checkoutLinks, feature) : null;
  if (typeof link !== "string" || !link.startsWith("https://")) return text("not found", 404);
  return new Response(null, { status: 302, headers: { location: link, "cache-control": "no-store" } });
}

function handleSuccess(url, cfg) {
  const asked = url.searchParams.get("checkout_id") ?? "";
  if (!isUuid(asked)) return text("Missing or bad checkout_id.", 400);
  return new Response(successPage(asked.toLowerCase(), cfg.activateScheme), {
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "content-security-policy":
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    },
  });
}

const ROUTES = [
  { method: "POST", match: (p) => p === "/polar/webhook", webhook: true, run: (_u, req, env, cfg) => handleWebhook(req, env, cfg) },
  { method: "GET", match: (p) => p === "/chorus/license", run: handleLicense },
  { method: "POST", match: (p) => p === "/chorus/restore", run: (_u, req, env, cfg) => handleRestore(req, env, cfg) },
  { method: "GET", match: (p) => p === "/chorus/revoked", run: (url, _r, env) => handleRevoked(url, env) },
  { method: "GET", match: (p) => p === "/chorus/success", run: (u, _r, _e, cfg) => handleSuccess(u, cfg) },
  { method: "GET", match: (p) => p.startsWith("/chorus/buy/"), run: (u, _r, _e, cfg) => handleBuy(u, cfg) },
];

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const matches = ROUTES.filter((route) => route.match(url.pathname));
    if (matches.length === 0) return text("not found", 404);
    const route = matches.find((r) => r.method === request.method);
    if (!route) return text("method not allowed", 405);

    const cfg = loadConfig(env);
    if (!cfg.ok) {
      console.error(`config: ${cfg.problems.join("; ")}`);
      // 500 on the webhook so Polar retries; 503 elsewhere.
      return route.webhook ? text("not configured", 500) : text("unavailable", 503);
    }
    try {
      return await route.run(url, request, env, cfg);
    } catch (error) {
      console.error(`unhandled: ${error?.name ?? "Error"}`);
      return text("server error", 500);
    }
  },
};
