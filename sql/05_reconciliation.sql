-- Reconciliation checks: ensure gold aggregates match silver totals (within tolerance)

-- 1) Payments totals
SELECT
  'payments_total_billed' AS check_name,
  (SELECT sum(billed_amount) FROM silver.payments) AS silver_value,
  (SELECT sum(total_billed) FROM gold.agg_monthly_revenue) AS gold_value,
  (SELECT sum(billed_amount) FROM silver.payments) - (SELECT sum(total_billed) FROM gold.agg_monthly_revenue) AS diff;

SELECT
  'payments_total_paid' AS check_name,
  (SELECT sum(paid_amount) FROM silver.payments) AS silver_value,
  (SELECT sum(total_paid) FROM gold.agg_monthly_revenue) AS gold_value,
  (SELECT sum(paid_amount) FROM silver.payments) - (SELECT sum(total_paid) FROM gold.agg_monthly_revenue) AS diff;

-- 2) Usage totals
SELECT
  'usage_total_charge' AS check_name,
  (SELECT sum(charge_amount) FROM silver.usage_events) AS silver_value,
  (SELECT sum(total_usage_charge) FROM gold.agg_usage_monthly) AS gold_value,
  (SELECT sum(charge_amount) FROM silver.usage_events) - (SELECT sum(total_usage_charge) FROM gold.agg_usage_monthly) AS diff;

SELECT
  'usage_total_units' AS check_name,
  (SELECT sum(units) FROM silver.usage_events) AS silver_value,
  (SELECT sum(total_units) FROM gold.agg_usage_monthly) AS gold_value,
  (SELECT sum(units) FROM silver.usage_events) - (SELECT sum(total_units) FROM gold.agg_usage_monthly) AS diff;
