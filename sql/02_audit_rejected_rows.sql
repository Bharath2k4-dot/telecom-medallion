CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS audit.rejected_rows (
  reject_id BIGSERIAL PRIMARY KEY,
  run_id TEXT NOT NULL,
  layer TEXT NOT NULL,              -- 'silver'
  source_table TEXT NOT NULL,       -- bronze table name
  target_table TEXT NOT NULL,       -- silver table name
  reason TEXT NOT NULL,             -- why rejected
  row_data JSONB NOT NULL,          -- raw record
  rejected_at TIMESTAMP NOT NULL DEFAULT NOW()
);

-- helpful index for debugging
CREATE INDEX IF NOT EXISTS idx_rejected_rows_run
ON audit.rejected_rows(run_id);
