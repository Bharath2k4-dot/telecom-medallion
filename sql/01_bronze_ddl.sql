CREATE SCHEMA IF NOT EXISTS bronze;

DROP TABLE IF EXISTS bronze.customers_raw;
CREATE TABLE bronze.customers_raw (
  customer_id TEXT,
  full_name TEXT,
  email TEXT,
  phone TEXT,
  city TEXT,
  state TEXT,
  signup_date DATE,
  segment TEXT,
  status TEXT
);

DROP TABLE IF EXISTS bronze.plans_raw;
CREATE TABLE bronze.plans_raw (
  plan_id TEXT,
  plan_name TEXT,
  plan_type TEXT,
  monthly_fee NUMERIC,
  data_gb NUMERIC,
  voice_minutes INTEGER,
  sms_count INTEGER,
  is_5g TEXT,
  created_date DATE,
  status TEXT
);

DROP TABLE IF EXISTS bronze.subscriptions_raw;
CREATE TABLE bronze.subscriptions_raw (
  subscription_id TEXT,
  customer_id TEXT,
  plan_id TEXT,
  start_date DATE,
  end_date DATE,
  status TEXT,
  auto_pay TEXT,
  discount_pct NUMERIC
);

DROP TABLE IF EXISTS bronze.usage_events_raw;
CREATE TABLE bronze.usage_events_raw (
  event_id TEXT,
  subscription_id TEXT,
  event_ts TIMESTAMP,
  event_type TEXT,
  units NUMERIC,
  charge_amount NUMERIC,
  network_type TEXT,
  roaming_flag TEXT,
  cell_tower_id TEXT
);

DROP TABLE IF EXISTS bronze.payments_raw;
CREATE TABLE bronze.payments_raw (
  payment_id TEXT,
  subscription_id TEXT,
  bill_month DATE,
  billed_amount NUMERIC,
  paid_amount NUMERIC,
  payment_date DATE,
  payment_method TEXT,
  payment_status TEXT,
  late_fee NUMERIC
);
