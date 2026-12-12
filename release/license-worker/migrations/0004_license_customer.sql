-- Who bought: lets Restore find a customer's live license for a feature when
-- Polar's answer names no order and a different order of theirs was refunded.
ALTER TABLE licenses ADD COLUMN customer_id TEXT;

CREATE INDEX licenses_customer_feature ON licenses (customer_id, feature);
