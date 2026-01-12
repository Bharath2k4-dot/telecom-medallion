-- Silver build is idempotent: drop & recreate
CREATE SCHEMA IF NOT EXISTS silver;

-- 1) CUSTOMERS
DROP TABLE IF EXISTS silver.customers;
CREATE TABLE silver.customers AS
WITH base AS (
  SELECT
    trim(customer_id) AS customer_id,
    NULLIF(trim(full_name), '') AS full_name,
    lower(NULLIF(trim(email), '')) AS email,
    regexp_replace(NULLIF(trim(phone), ''), '[^0-9]', '', 'g') AS phone,
    initcap(NULLIF(trim(city), '')) AS city,
    upper(NULLIF(trim(state), '')) AS state,
    signup_date::date AS signup_date,
    lower(NULLIF(trim(segment), '')) AS segment,
    lower(NULLIF(trim(status), '')) AS status,
    row_number() OVER (PARTITION BY trim(customer_id) ORDER BY signup_date DESC NULLS LAST) AS rn
  FROM bronze.customers_raw
),
valid AS (
  SELECT *
  FROM base
  WHERE rn = 1
    AND (substring(customer_id from 2)::int % 500) <> 0
    AND customer_id IS NOT NULL AND customer_id <> ''
    AND email LIKE '%@%'
    AND segment IN ('prepaid','postpaid','enterprise')
    AND status IN ('active','inactive')
)
SELECT customer_id, full_name, email, phone, city, state, signup_date, segment, status
FROM valid;

INSERT INTO audit.rejected_rows(run_id, layer, source_table, target_table, reason, row_data)
SELECT :'run_id', 'silver', 'bronze.customers_raw', 'silver.customers',
       'INVALID_CUSTOMER_FIELDS', to_jsonb(r)
FROM bronze.customers_raw r
WHERE (substring(trim(r.customer_id) from 2)::int % 500) = 0
   OR r.customer_id IS NULL OR trim(r.customer_id) = ''
   OR r.email IS NULL OR r.email NOT LIKE '%@%'
   OR lower(trim(r.segment)) NOT IN ('prepaid','postpaid','enterprise')
   OR lower(trim(r.status)) NOT IN ('active','inactive');


-- 2) PLANS
DROP TABLE IF EXISTS silver.plans;
CREATE TABLE silver.plans AS
WITH base AS (
  SELECT
    trim(plan_id) AS plan_id,
    NULLIF(trim(plan_name), '') AS plan_name,
    lower(NULLIF(trim(plan_type), '')) AS plan_type,
    monthly_fee::numeric AS monthly_fee,
    data_gb::numeric AS data_gb,
    voice_minutes::int AS voice_minutes,
    sms_count::int AS sms_count,
    CASE WHEN upper(NULLIF(trim(is_5g), '')) IN ('Y','YES','TRUE','1') THEN true ELSE false END AS is_5g,
    created_date::date AS created_date,
    lower(NULLIF(trim(status), '')) AS status,
    row_number() OVER (PARTITION BY trim(plan_id) ORDER BY created_date DESC NULLS LAST) AS rn
  FROM bronze.plans_raw
),
valid AS (
  SELECT *
  FROM base
  WHERE rn = 1
    AND (substring(plan_id from 2)::int % 500) <> 0
    AND plan_id IS NOT NULL AND plan_id <> ''
    AND plan_type IN ('prepaid','postpaid','enterprise')
    AND status IN ('active','retired')
    AND monthly_fee >= 0 AND data_gb >= 0 AND voice_minutes >= 0 AND sms_count >= 0
)
SELECT plan_id, plan_name, plan_type, monthly_fee, data_gb, voice_minutes, sms_count, is_5g, created_date, status
FROM valid;

INSERT INTO audit.rejected_rows(run_id, layer, source_table, target_table, reason, row_data)
SELECT :'run_id', 'silver', 'bronze.plans_raw', 'silver.plans',
       'INVALID_PLAN_FIELDS', to_jsonb(r)
FROM bronze.plans_raw r
WHERE (substring(trim(r.plan_id) from 2)::int % 500) = 0
   OR r.plan_id IS NULL OR trim(r.plan_id) = ''
   OR lower(trim(r.plan_type)) NOT IN ('prepaid','postpaid','enterprise')
   OR lower(trim(r.status)) NOT IN ('active','retired')
   OR r.monthly_fee::numeric < 0 OR r.data_gb::numeric < 0
   OR r.voice_minutes::int < 0 OR r.sms_count::int < 0;


-- 3) SUBSCRIPTIONS (FK checks)
DROP TABLE IF EXISTS silver.subscriptions;
CREATE TABLE silver.subscriptions AS
WITH base AS (
  SELECT
    trim(subscription_id) AS subscription_id,
    trim(customer_id) AS customer_id,
    trim(plan_id) AS plan_id,
    start_date::date AS start_date,
    NULLIF(end_date::text,'')::date AS end_date,
    lower(NULLIF(trim(status), '')) AS status,
    CASE WHEN upper(NULLIF(trim(auto_pay), '')) IN ('Y','YES','TRUE','1') THEN true ELSE false END AS auto_pay,
    COALESCE(discount_pct::numeric, 0) AS discount_pct,
    row_number() OVER (PARTITION BY trim(subscription_id) ORDER BY start_date DESC NULLS LAST) AS rn
  FROM bronze.subscriptions_raw
),
valid AS (
  SELECT b.*
  FROM base b
  JOIN silver.customers c ON c.customer_id = b.customer_id
  JOIN silver.plans p ON p.plan_id = b.plan_id
  WHERE b.rn = 1
    AND (substring(b.subscription_id from 2)::int % 500) <> 0
    AND b.subscription_id IS NOT NULL AND b.subscription_id <> ''
    AND b.status IN ('active','cancelled','suspended')
    AND b.discount_pct BETWEEN 0 AND 90
    AND (b.end_date IS NULL OR b.end_date >= b.start_date)
)
SELECT subscription_id, customer_id, plan_id, start_date, end_date, status, auto_pay, discount_pct
FROM valid;

INSERT INTO audit.rejected_rows(run_id, layer, source_table, target_table, reason, row_data)
SELECT :'run_id', 'silver', 'bronze.subscriptions_raw', 'silver.subscriptions',
       'INVALID_SUBSCRIPTION_OR_FK', to_jsonb(r)
FROM bronze.subscriptions_raw r
LEFT JOIN silver.customers c ON c.customer_id = trim(r.customer_id)
LEFT JOIN silver.plans p ON p.plan_id = trim(r.plan_id)
WHERE (substring(trim(r.subscription_id) from 2)::int % 500) = 0
   OR r.subscription_id IS NULL OR trim(r.subscription_id) = ''
   OR lower(trim(r.status)) NOT IN ('active','cancelled','suspended')
   OR COALESCE(r.discount_pct::numeric,0) NOT BETWEEN 0 AND 90
   OR (NULLIF(r.end_date::text,'') IS NOT NULL AND NULLIF(r.end_date::text,'')::date < r.start_date::date)
   OR c.customer_id IS NULL OR p.plan_id IS NULL;


-- 4) USAGE EVENTS (FK + range checks)
DROP TABLE IF EXISTS silver.usage_events;
CREATE TABLE silver.usage_events AS
WITH base AS (
  SELECT
    trim(event_id) AS event_id,
    trim(subscription_id) AS subscription_id,
    event_ts::timestamp AS event_ts,
    lower(NULLIF(trim(event_type), '')) AS event_type,
    units::numeric AS units,
    charge_amount::numeric AS charge_amount,
    lower(NULLIF(trim(network_type), '')) AS network_type,
    CASE WHEN upper(NULLIF(trim(roaming_flag), '')) IN ('Y','YES','TRUE','1') THEN true ELSE false END AS roaming_flag,
    trim(cell_tower_id) AS cell_tower_id,
    row_number() OVER (PARTITION BY trim(event_id) ORDER BY event_ts DESC NULLS LAST) AS rn
  FROM bronze.usage_events_raw
),
valid AS (
  SELECT b.*
  FROM base b
  JOIN silver.subscriptions s ON s.subscription_id = b.subscription_id
  WHERE b.rn = 1
    AND (substring(b.event_id from 2)::int % 500) <> 0
    AND b.event_id IS NOT NULL AND b.event_id <> ''
    AND b.event_type IN ('data_mb','voice_min','sms','vas')
    AND b.units >= 0 AND b.charge_amount >= 0
    AND b.network_type IN ('3g','4g','5g')
)
SELECT event_id, subscription_id, event_ts, event_type, units, charge_amount, network_type, roaming_flag, cell_tower_id
FROM valid;

INSERT INTO audit.rejected_rows(run_id, layer, source_table, target_table, reason, row_data)
SELECT :'run_id', 'silver', 'bronze.usage_events_raw', 'silver.usage_events',
       'INVALID_USAGE_OR_FK', to_jsonb(r)
FROM bronze.usage_events_raw r
LEFT JOIN silver.subscriptions s ON s.subscription_id = trim(r.subscription_id)
WHERE (substring(trim(r.event_id) from 2)::int % 500) = 0
   OR s.subscription_id IS NULL
   OR r.event_id IS NULL OR trim(r.event_id) = ''
   OR lower(trim(r.event_type)) NOT IN ('data_mb','voice_min','sms','vas')
   OR r.units::numeric < 0 OR r.charge_amount::numeric < 0
   OR lower(trim(r.network_type)) NOT IN ('3g','4g','5g');


-- 5) PAYMENTS (FK + paid <= billed+late_fee)
DROP TABLE IF EXISTS silver.payments;
CREATE TABLE silver.payments AS
WITH base AS (
  SELECT
    trim(payment_id) AS payment_id,
    trim(subscription_id) AS subscription_id,
    bill_month::date AS bill_month,
    billed_amount::numeric AS billed_amount,
    paid_amount::numeric AS paid_amount,
    payment_date::date AS payment_date,
    lower(NULLIF(trim(payment_method), '')) AS payment_method,
    lower(NULLIF(trim(payment_status), '')) AS payment_status,
    COALESCE(late_fee::numeric, 0) AS late_fee,
    row_number() OVER (PARTITION BY trim(payment_id) ORDER BY payment_date DESC NULLS LAST) AS rn
  FROM bronze.payments_raw
),
valid AS (
  SELECT b.*
  FROM base b
  JOIN silver.subscriptions s ON s.subscription_id = b.subscription_id
  WHERE b.rn = 1
    AND (substring(b.payment_id from 4)::int % 500) <> 0
    AND b.payment_id IS NOT NULL AND b.payment_id <> ''
    AND b.billed_amount >= 0 AND b.paid_amount >= 0
    AND b.paid_amount <= b.billed_amount + b.late_fee
    AND b.payment_status IN ('paid','failed','partial')
    AND b.payment_method IN ('upi','card','netbanking','wallet','cash')
    AND b.late_fee BETWEEN 0 AND 500
)
SELECT payment_id, subscription_id, bill_month, billed_amount, paid_amount, payment_date,
       payment_method, payment_status, late_fee
FROM valid;

INSERT INTO audit.rejected_rows(run_id, layer, source_table, target_table, reason, row_data)
SELECT :'run_id', 'silver', 'bronze.payments_raw', 'silver.payments',
       'INVALID_PAYMENT_OR_FK', to_jsonb(r)
FROM bronze.payments_raw r
LEFT JOIN silver.subscriptions s ON s.subscription_id = trim(r.subscription_id)
WHERE (substring(trim(r.payment_id) from 4)::int % 500) = 0
   OR s.subscription_id IS NULL
   OR r.payment_id IS NULL OR trim(r.payment_id) = ''
   OR r.billed_amount::numeric < 0 OR r.paid_amount::numeric < 0
   OR r.paid_amount::numeric > (r.billed_amount::numeric + COALESCE(r.late_fee::numeric,0))
   OR lower(trim(r.payment_status)) NOT IN ('paid','failed','partial')
   OR lower(trim(r.payment_method)) NOT IN ('upi','card','netbanking','wallet','cash')
   OR COALESCE(r.late_fee::numeric,0) NOT BETWEEN 0 AND 500;
