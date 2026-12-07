"""Update 1 tables for the app's init_db.py: impact results and past assessments (U1-06, U1-07), plus the one-time
rule changes 001 (U1-01 … U1-05). Same pattern as eligibility_schema.py, whose statement splitter it reuses.

    import impact_schema
    impact_schema.ensure_schema(conn, postgres=...)     # in init_db's Store, after eligibility_schema.ensure_schema
    impact_schema.apply_update_1(conn, postgres=...)    # for `init_db.py --apply-update-1`: runs the two 001 files once

The SQL lives beside this module and runs as written, one statement at a time, on the caller's connection and
transaction; nothing here commits.
"""
from __future__ import annotations

from pathlib import Path

import eligibility_schema   # app's eligibility/ folder (on sys.path through init_db.py)

HERE = Path(__file__).resolve().parent
FILES = {True: "impact schema postgres.sql", False: "impact schema sqlite.sql"}
UPDATE_1 = {True: "001 ira rules postgres.sql", False: "001 ira rules sqlite.sql"}
APP_TEXTS = "001 app tables.sql"   # both databases: input_option / input_value Mode of Administration texts (U1-04)


def ddl(postgres: bool) -> str:
    """The impact table definitions as SQL text (for init_db.py --schema)."""
    return (HERE / FILES[postgres]).read_text(encoding="utf-8")


def _run(conn, sql: str) -> None:
    for stmt in eligibility_schema.statements(sql):
        if stmt.upper().startswith(("PRAGMA", "BEGIN", "COMMIT")):   # the connection owns these
            continue
        conn.execute(stmt)


def ensure_schema(conn, *, postgres: bool) -> None:
    """Create the impact tables, views and triggers if missing. Safe on every start; never drops data."""
    _run(conn, ddl(postgres))


def apply_update_1(conn, *, postgres: bool) -> bool:
    """Run "001 ira rules …sql" once. Returns False (nothing changed) when IRA-IMP-01 already exists.
    Refuses when the eligibility base data is not loaded. The caller commits (or rolls back on error)."""
    if not conn.execute("SELECT COUNT(*) FROM policy_rule").fetchone()[0]:
        raise RuntimeError("load the eligibility base data first (init_db.py --seed-eligibility)")
    if conn.execute("SELECT COUNT(*) FROM policy_rule WHERE rule_id = 'IRA-IMP-01'").fetchone()[0]:
        return False
    if not postgres:   # SQLite runs DDL outside a transaction unless one is open: keep 001 all-or-nothing
        conn.execute("SAVEPOINT update_1")   # the caller's commit / rollback ends it
    _run(conn, (HERE / UPDATE_1[postgres]).read_text(encoding="utf-8"))
    _run(conn, (HERE / APP_TEXTS).read_text(encoding="utf-8"))   # same transaction: catalogue, values and rules change together
    eligibility_schema.ensure_schema(conn, postgres=postgres)   # SQLite: 001 drops the two views; put them back
    ensure_schema(conn, postgres=postgres)
    return True
