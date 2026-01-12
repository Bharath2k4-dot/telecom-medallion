import os
import sys
import subprocess
from datetime import datetime
from dotenv import load_dotenv
from sqlalchemy import create_engine, text

load_dotenv("config/.env")

DB_URL = os.getenv("DB_URL")
if not DB_URL:
    raise RuntimeError("DB_URL missing. Check config/.env")

ENGINE = create_engine(DB_URL)
PSQL_CONN = "postgresql://telecom_user:telecom_pass@localhost:5432/telecom_db"

def log_etl(run_id, step, dataset, status, message=""):
    with ENGINE.begin() as conn:
        conn.execute(text("""
          INSERT INTO audit.etl_run_log
          (run_id, step, dataset, started_at, ended_at, status, message)
          VALUES (:run_id, :step, :dataset, :started_at, :ended_at, :status, :message)
        """), {
            "run_id": run_id,
            "step": step,
            "dataset": dataset,
            "started_at": datetime.utcnow(),
            "ended_at": datetime.utcnow(),
            "status": status,
            "message": message[:1000]
        })

def run_psql_file(sql_path: str, run_id: str | None = None):
    cmd = ["psql", PSQL_CONN]
    if run_id is not None:
        cmd += ["-v", f"run_id='{run_id}'"]
    cmd += ["-f", sql_path]
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(f"psql failed for {sql_path}\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}")
    return result.stdout

def build_silver():
    run_id = datetime.utcnow().strftime("%Y%m%dT%H%M%SZ")
    try:
        run_psql_file("sql/02_audit_rejected_rows.sql", run_id)
        run_psql_file("sql/03_build_silver.sql", run_id)

        with ENGINE.begin() as conn:
            counts = conn.execute(text("""
              SELECT 'customers' t, count(*) c FROM silver.customers
              UNION ALL SELECT 'plans', count(*) FROM silver.plans
              UNION ALL SELECT 'subscriptions', count(*) FROM silver.subscriptions
              UNION ALL SELECT 'usage_events', count(*) FROM silver.usage_events
              UNION ALL SELECT 'payments', count(*) FROM silver.payments
              UNION ALL SELECT 'rejected_rows_this_run', count(*) FROM audit.rejected_rows WHERE run_id = :run_id
            """), {"run_id": run_id}).fetchall()

        summary = "; ".join([f"{t}={c}" for t, c in counts])
        log_etl(run_id, "build_silver", "silver_layer", "success", summary)
        print("✅ build_silver completed")
        print(summary)
        return run_id

    except Exception as e:
        log_etl(run_id, "build_silver", "silver_layer", "failed", str(e))
        raise

def build_gold():
    run_id = datetime.utcnow().strftime("%Y%m%dT%H%M%SZ")
    try:
        out = run_psql_file("sql/04_build_gold.sql", None)
        log_etl(run_id, "build_gold", "gold_layer", "success", "gold tables built")
        print("✅ build_gold completed")
        return run_id
    except Exception as e:
        log_etl(run_id, "build_gold", "gold_layer", "failed", str(e))
        raise

def reconcile():
    out = run_psql_file("sql/05_reconciliation.sql", None)
    os.makedirs("logs", exist_ok=True)
    with open("logs/day3_reconciliation.txt", "w", encoding="utf-8") as f:
        f.write(out)
    print("✅ reconciliation saved to logs/day3_reconciliation.txt")

def load_bronze():
    # uses your existing loader
    result = subprocess.run([sys.executable, "src/load_bronze.py"], capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(f"load_bronze failed\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}")
    print(result.stdout.strip())

def all_pipeline():
    load_bronze()
    build_silver()
    build_gold()
    reconcile()
    print("✅ all pipeline completed (bronze → silver → gold)")

def main():
    if len(sys.argv) < 2:
        print("Usage: python etl.py build_silver | build_gold | all")
        sys.exit(1)

    cmd = sys.argv[1].lower()
    if cmd == "build_silver":
        build_silver()
    elif cmd == "build_gold":
        build_gold()
    elif cmd == "all":
        all_pipeline()
    else:
        raise ValueError(f"Unknown command: {cmd}")

if __name__ == "__main__":
    main()
