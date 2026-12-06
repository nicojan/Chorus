-- A refund can arrive before its order.paid, or with no license row at all.
-- This table remembers every full refund so a later paid event, a checkout
-- lookup or a restore cannot bring the license back.
CREATE TABLE refunds (
  order_id    TEXT PRIMARY KEY,
  checkout_id TEXT,
  refunded_at TEXT NOT NULL
);

CREATE INDEX refunds_checkout_id ON refunds (checkout_id);
