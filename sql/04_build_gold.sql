CREATE SCHEMA IF NOT EXISTS gold;

-- 1) Aggregate: Monthly revenue + collection metrics
DROP TABLE IF EXISTS gold.agg_monthly_revenue;
CREATE TABLE gold.agg_monthly_revenue AS
SELECT
  date_trunc('month', bill_month)::date AS bill_month,
  count(DISTINCT subscription_id) AS active_subscriptions_with_bill,
  sum(billed_amount) AS total_billed,
  sum(paid_amount) AS total_paid,
  sum(late_fee) AS total_late_fee,
  avg(CASE WHEN billed_amount > 0 THEN paid_amount / billed_amount ELSE NULL END) AS avg_collection_ratio,
  sum(CASE WHEN payment_status = 'failed' THEN 1 ELSE 0 END) AS failed_payments,
  sum(CASE WHEN payment_status = 'partial' THEN 1 ELSE 0 END) AS partial_payments
FROM silver.payments
GROUP BY 1;

-- 2) Aggregate: Usage by month + event type + network (for usage KPIs)
DROP TABLE IF EXISTS gold.agg_usage_monthly;
CREATE TABLE gold.agg_usage_monthly AS
SELECT
  date_trunc('month', event_ts)::date AS usage_month,
  event_type,
  network_type,
  count(*) AS events,
  sum(units) AS total_units,
  sum(charge_amount) AS total_usage_charge,
  sum(CASE WHEN roaming_flag THEN 1 ELSE 0 END) AS roaming_events
FROM silver.usage_events
GROUP BY 1,2,3;

-- 3) Wide dashboard table: one row per subscription per billing month
-- combines customer + plan + subscription + payment + usage summaries
DROP TABLE IF EXISTS gold.dashboard_subscription_month;
CREATE TABLE gold.dashboard_subscription_month AS
WITH payment_m AS (
  SELECT
    subscription_id,
    date_trunc('month', bill_month)::date AS month,
    sum(billed_amount) AS billed_amount,
    sum(paid_amount) AS paid_amount,
    sum(late_fee) AS late_fee,
    max(payment_status) FILTER (WHERE payment_status IS NOT NULL) AS payment_status
  FROM silver.payments
  GROUP BY 1,2
),
usage_m AS (
  SELECT
    subscription_id,
    date_trunc('month', event_ts)::date AS month,
    sum(CASE WHEN event_type='data_mb' THEN units ELSE 0 END) AS data_mb,
    sum(CASE WHEN event_type='voice_min' THEN units ELSE 0 END) AS voice_min,
    sum(CASE WHEN event_type='sms' THEN units ELSE 0 END) AS sms_cnt,
    sum(CASE WHEN event_type='vas' THEN charge_amount ELSE 0 END) AS vas_charge,
    sum(charge_amount) AS usage_charge,
    sum(CASE WHEN roaming_flag THEN 1 ELSE 0 END) AS roaming_events,
    max(network_type) FILTER (WHERE network_type IS NOT NULL) AS dominant_network
  FROM silver.usage_events
  GROUP BY 1,2
),
months AS (
  -- all months that appear in either payments or usage
  SELECT subscription_id, month FROM payment_m
  UNION
  SELECT subscription_id, month FROM usage_m
)
SELECT
  m.month AS month,
  s.subscription_id,
  s.status AS subscription_status,
  s.auto_pay,
  s.discount_pct,

  c.customer_id,
  c.segment AS customer_segment,
  c.state AS customer_state,
  c.city AS customer_city,
  c.status AS customer_status,

  p.plan_id,
  p.plan_type,
  p.plan_name,
  p.monthly_fee,
  p.data_gb,
  p.voice_minutes,
  p.sms_count,
  p.is_5g,

  COALESCE(pm.billed_amount, 0) AS billed_amount,
  COALESCE(pm.paid_amount, 0) AS paid_amount,
  COALESCE(pm.late_fee, 0) AS late_fee,
  COALESCE(pm.payment_status, 'no_bill') AS payment_status,

  COALESCE(um.data_mb, 0) AS data_mb,
  COALESCE(um.voice_min, 0) AS voice_min,
  COALESCE(um.sms_cnt, 0) AS sms_cnt,
  COALESCE(um.vas_charge, 0) AS vas_charge,
  COALESCE(um.usage_charge, 0) AS usage_charge,
  COALESCE(um.roaming_events, 0) AS roaming_events,
  COALESCE(um.dominant_network, 'unknown') AS dominant_network,

  -- KPI helpers
  CASE WHEN COALESCE(pm.billed_amount,0) > 0 THEN COALESCE(pm.paid_amount,0)/pm.billed_amount ELSE NULL END AS collection_ratio,
  (COALESCE(pm.billed_amount,0) - COALESCE(pm.paid_amount,0)) AS outstanding_amount
FROM months m
JOIN silver.subscriptions s ON s.subscription_id = m.subscription_id
JOIN silver.customers c ON c.customer_id = s.customer_id
JOIN silver.plans p ON p.plan_id = s.plan_id
LEFT JOIN payment_m pm ON pm.subscription_id = m.subscription_id AND pm.month = m.month
LEFT JOIN usage_m um ON um.subscription_id = m.subscription_id AND um.month = m.month;

-- Helpful indexes (for BI performance)
CREATE INDEX IF NOT EXISTS idx_gold_dash_month ON gold.dashboard_subscription_month(month);
CREATE INDEX IF NOT EXISTS idx_gold_dash_sub ON gold.dashboard_subscription_month(subscription_id);
