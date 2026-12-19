-- Polar's license-key check may not name the order. A refund then has to be
-- matched by who bought which feature, so the refunds table keeps both.
ALTER TABLE refunds ADD COLUMN customer_id TEXT;
ALTER TABLE refunds ADD COLUMN feature TEXT;

CREATE INDEX refunds_customer_feature ON refunds (customer_id, feature);
