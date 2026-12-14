"""
Migration: Add settlement verification columns to the settlements table.
Run once: python scripts/migrate_settlement_verify.py
Safe to run multiple times (checks if column already exists).
"""
import sys
import os
PROJECT_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.join(PROJECT_ROOT, "backend"))

from app.db.session import engine
from sqlalchemy import inspect, text

def run():
    with engine.connect() as conn:
        columns = {column["name"] for column in inspect(conn).get_columns("settlements")}

        if "is_verified" not in columns:
            conn.execute(text(
                "ALTER TABLE settlements ADD COLUMN is_verified BOOLEAN NOT NULL DEFAULT FALSE"
            ))
            print("Added column: is_verified")
        else:
            print("Column is_verified already exists, skipping.")

        if "verified_by_id" not in columns:
            conn.execute(text(
                "ALTER TABLE settlements ADD COLUMN verified_by_id INTEGER REFERENCES users(id)"
            ))
            print("Added column: verified_by_id")
        else:
            print("Column verified_by_id already exists, skipping.")

        if "verified_at" not in columns:
            conn.execute(text(
                "ALTER TABLE settlements ADD COLUMN verified_at TIMESTAMP"
            ))
            print("Added column: verified_at")
        else:
            print("Column verified_at already exists, skipping.")

        conn.commit()
        print("Migration complete!")

if __name__ == "__main__":
    run()
