-- One row per paid Polar order. order_id is Polar's order id, or the checkout id
-- when the license was issued from the checkout before the webhook arrived.
CREATE TABLE licenses (
  order_id    TEXT PRIMARY KEY,
  checkout_id TEXT UNIQUE,
  feature     TEXT NOT NULL,
  license     TEXT NOT NULL,
  created_at  TEXT NOT NULL,
  refunded_at TEXT
);
