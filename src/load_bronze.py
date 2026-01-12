import hashlib
import os
from datetime import datetime
import pandas as pd
from sqlalchemy import create_engine, text
from dotenv import load_dotenv

load_dotenv("config/.env")

DB_URL = os.getenv("DB_URL")
if not DB_URL:
    raise RuntimeError("DB_URL missing. Check config/.env")

ENGINE = create_engine(DB_URL)

DATASETS = [
    ("customers_raw", "bronze/customers_raw.csv", "bronze.customers_raw"),
    ("plans_raw", "bronze/plans_raw.csv", "bronze.plans_raw"),
    ("subscriptions_raw", "bronze/subscriptions_raw.csv", "bronze.subscriptions_raw"),
    ("usage_events_raw", "bronze/usage_events_raw.csv", "bronze.usage_events_raw"),
    ("payments_raw", "bronze/payments_raw.csv", "bronze.payments_raw"),
]

def file_checksum(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def log_run(run_id, step, dataset, started, ended, status, row_count, checksum, message=""):
    with ENGINE.begin() as conn:
        conn.execute(text("""
            INSERT INTO audit.etl_run_log
            (run_id, step, dataset, started_at, ended_at, status, row_count, checksum, message)
            VALUES (:run_id, :step, :dataset, :started_at, :ended_at, :status, :row_count, :checksum, :message)
        """), {
            "run_id": run_id,
            "step": step,
            "dataset": dataset,
            "started_at": started,
            "ended_at": ended,
            "status": status,
            "row_count": row_count,
            "checksum": checksum,
            "message": message[:1000]
        })

def load_one(run_id, dataset_name, csv_file, table):
    csv_path = os.path.join("bronze_inputs", os.path.basename(csv_file))
    started = datetime.utcnow()
    status = "success"
    msg = ""
    rows = 0
    checksum = ""

    try:
        if not os.path.exists(csv_path):
            raise FileNotFoundError(f"Missing CSV: {csv_path}")

        checksum = file_checksum(csv_path)
        df = pd.read_csv(csv_path)
        rows = len(df)

        with ENGINE.begin() as conn:
            conn.execute(text(f"TRUNCATE TABLE {table};"))

        df.to_sql(
            table.split(".")[1],
            ENGINE,
            schema=table.split(".")[0],
            if_exists="append",
            index=False,
            chunksize=5000,
            method="multi"
        )

    except Exception as e:
        status = "failed"
        msg = str(e)

    ended = datetime.utcnow()
    log_run(run_id, "load_bronze", dataset_name, started, ended, status, rows, checksum, msg)

    if status != "success":
        raise RuntimeError(f"Load failed for {dataset_name}: {msg}")

def run():
    run_id = datetime.utcnow().strftime("%Y%m%dT%H%M%SZ")
    for name, csv_path, table in DATASETS:
        load_one(run_id, name, csv_path, table)
    print("✅ Bronze load complete")

if __name__ == "__main__":
    run()
