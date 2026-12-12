// D1 access: the licenses and refunds tables (migrations/).

// Returns the number of rows written: 0 when the order id or checkout id was taken.
export async function insertLicense(db, row) {
  const { meta } = await db
    .prepare(
      "INSERT OR IGNORE INTO licenses (order_id, checkout_id, feature, license, created_at, refunded_at, customer_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
    )
    .bind(row.orderId, row.checkoutId, row.feature, row.license, row.createdAt, row.refundedAt ?? null, row.customerId ?? null)
    .run();
  return meta.changes;
}

export function findByCheckout(db, checkoutId) {
  return db.prepare("SELECT * FROM licenses WHERE checkout_id = ?").bind(checkoutId).first();
}

export function findByOrder(db, orderId) {
  return db.prepare("SELECT * FROM licenses WHERE order_id = ?").bind(orderId).first();
}

// True when a full refund is on record for the order or the checkout.
export async function isRefunded(db, { orderId = null, checkoutId = null }) {
  const row = await db
    .prepare("SELECT 1 AS hit FROM refunds WHERE order_id = ? OR checkout_id = ?")
    .bind(orderId, checkoutId)
    .first();
  return row !== null;
}

// True when a full refund is on record for this customer and feature. Used only
// when Polar names no order, so the refund cannot be matched by order id.
// Whether a full refund for this customer and feature could be the purchase a key
// with no order came from. Polar makes a key when its order is paid, so a refund
// recorded before the key existed belongs to an earlier order: the key is a later
// purchase. With no readable `keyCreatedAt`, any refund counts.
export async function isRefundedForCustomer(db, { customerId, feature, keyCreatedAt = null }) {
  if (!customerId || !feature) return false;
  const { results } = await db
    .prepare("SELECT refunded_at FROM refunds WHERE customer_id = ? AND feature = ?")
    .bind(customerId, feature)
    .all();
  if (results.length === 0) return false;
  const created = Date.parse(keyCreatedAt ?? "");
  if (Number.isNaN(created)) return true;
  return results.some(({ refunded_at }) => {
    const refunded = Date.parse(refunded_at ?? "");
    return Number.isNaN(refunded) || refunded >= created;
  });
}

// A customer's live license for a feature, if they hold one: not refunded, and
// not a "key:" row (those stand for no known order). An "all" license covers any
// feature. Oldest first, so the earliest purchase is the one returned.
export function findLiveForCustomer(db, { customerId, feature }) {
  if (!customerId || !feature) return Promise.resolve(null);
  return db
    .prepare(
      "SELECT * FROM licenses WHERE customer_id = ? AND (feature = ? OR feature = 'all') AND refunded_at IS NULL AND order_id NOT LIKE 'key:%' ORDER BY created_at ASC LIMIT 1",
    )
    .bind(customerId, feature)
    .first();
}

// Attaches a checkout id to a row that has none.
export async function attachCheckout(db, { orderId, checkoutId }) {
  await db.prepare("UPDATE licenses SET checkout_id = ? WHERE order_id = ? AND checkout_id IS NULL").bind(checkoutId, orderId).run();
}

// Records a full refund whether or not a license row exists, then marks any row.
// Writing the same order again fills any column that was null and changes nothing
// that was already set, so a later, more complete event repairs an earlier one.
// A row made from a checkout has order_id = checkout id, so match on either.
export async function recordRefund(db, { orderId, checkoutId, customerId = null, feature = null, at }) {
  await db
    .prepare(
      `INSERT INTO refunds (order_id, checkout_id, refunded_at, customer_id, feature) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(order_id) DO UPDATE SET
         checkout_id = COALESCE(refunds.checkout_id, excluded.checkout_id),
         customer_id = COALESCE(refunds.customer_id, excluded.customer_id),
         feature = COALESCE(refunds.feature, excluded.feature)`,
    )
    .bind(orderId, checkoutId, at, customerId, feature)
    .run();
  await db
    .prepare("UPDATE licenses SET refunded_at = ? WHERE (order_id = ? OR checkout_id = ?) AND refunded_at IS NULL")
    .bind(at, orderId, checkoutId)
    .run();
}

// Two rows stand for one purchase: one under the order id, one under the checkout
// id. Keep the earlier-issued token (ties go to the order-id row), give the
// survivor both ids, and drop the other. Dropping a row cannot invalidate the
// token it held, because the app checks the signature, not this table. A refund
// recorded on either row is kept.
async function mergeRows(db, { byOrder, byCheckout, orderId, checkoutId }) {
  const orderRowFirst = byOrder.created_at <= byCheckout.created_at;
  const winner = orderRowFirst ? byOrder : byCheckout;
  const loser = orderRowFirst ? byCheckout : byOrder;
  await db.prepare("DELETE FROM licenses WHERE order_id = ?").bind(loser.order_id).run();
  await db
    .prepare("UPDATE licenses SET order_id = ?, checkout_id = ?, refunded_at = ?, customer_id = ? WHERE order_id = ?")
    .bind(orderId, checkoutId, winner.refunded_at ?? loser.refunded_at, winner.customer_id ?? loser.customer_id, winner.order_id)
    .run();
}

// order.paid arrived: reuse rows that already stand for this purchase so one
// purchase keeps one token. Returns true when such a row exists.
//  - a row under the real order id (made by Restore) gets the checkout id attached
//  - a separate row under the checkout id (made by the fallback) is merged into it
//  - with no order-id row, a fallback row (order_id = checkout id) is renamed
export async function adoptExisting(db, { orderId, checkoutId, customerId = null }) {
  const byOrder = await findByOrder(db, orderId);
  if (byOrder) {
    if (checkoutId) {
      const byCheckout = await findByCheckout(db, checkoutId);
      if (byCheckout && byCheckout.order_id !== orderId) await mergeRows(db, { byOrder, byCheckout, orderId, checkoutId });
      else if (!byCheckout && !byOrder.checkout_id) await attachCheckout(db, { orderId, checkoutId });
    }
    if (customerId && !byOrder.customer_id) {
      await db.prepare("UPDATE licenses SET customer_id = ? WHERE order_id = ? AND customer_id IS NULL").bind(customerId, orderId).run();
    }
    return true;
  }
  if (!checkoutId) return false;
  const { meta } = await db
    .prepare("UPDATE licenses SET order_id = ?, customer_id = COALESCE(customer_id, ?) WHERE order_id = ? AND checkout_id = ?")
    .bind(orderId, customerId, checkoutId, checkoutId)
    .run();
  return meta.changes > 0;
}

// Every id a refunded license may carry as its "order": the order id and the
// checkout id of each full refund, and of each license row marked refunded.
// Sorted, without duplicates. "key:" licenses are not listed: they name no
// order, so a refund cannot be tied to one (see README).
export async function refundedIds(db) {
  const { results: refunds } = await db.prepare("SELECT order_id, checkout_id FROM refunds").all();
  const { results: rows } = await db
    .prepare("SELECT order_id, checkout_id FROM licenses WHERE refunded_at IS NOT NULL")
    .all();
  const ids = new Set();
  for (const row of [...refunds, ...rows]) {
    for (const id of [row.order_id, row.checkout_id]) {
      if (typeof id === "string" && id !== "" && !id.startsWith("key:")) ids.add(id);
    }
  }
  return [...ids].sort();
}
