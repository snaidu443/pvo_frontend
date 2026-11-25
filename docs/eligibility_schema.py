"""Eligibility tables for the app's init_db.py (E1, E2 · 25 Nov 2026).

    from eligibility_schema import ensure_schema, seed, ddl
    ensure_schema(conn, postgres=...)   # in init_db's Store, inside its transaction: create the tables if missing
    seed(conn, postgres=...)            # for `init_db.py --seed-eligibility`: base data only when `policy` is empty

The SQL lives in the files beside this module: "eligibility schema postgres.sql" (Lakebase, production),
"eligibility schema sqlite.sql" (local) and "eligibility seed data.sql" (both). They are run as written, one
statement at a time on the caller's connection and transaction; nothing here commits. They are not passed through
backend.translate_ddl, because the JSON checks, trigger and view differ by database.
"""
from __future__ import annotations

from pathlib import Path

HERE = Path(__file__).resolve().parent
FILES = {True: "eligibility schema postgres.sql", False: "eligibility schema sqlite.sql"}
SEED_FILE = "eligibility seed data.sql"


def ddl(postgres: bool) -> str:
    """The eligibility table definitions as SQL text (for init_db.py --schema)."""
    return (HERE / FILES[postgres]).read_text(encoding="utf-8")


def statements(sql: str) -> list[str]:
    """Split a SQL script into statements. A statement ends with a line ending in ';' outside a $$ function body
    (PostgreSQL) and outside a trigger's BEGIN … END; block (SQLite). Comment-only lines are dropped."""
    out, cur, in_dollar, in_trigger = [], [], False, False
    for line in sql.splitlines():
        stripped = line.strip()
        if not cur and (not stripped or stripped.startswith("--")):
            continue
        cur.append(line)
        if line.count("$$") % 2:
            in_dollar = not in_dollar
        if not in_dollar and stripped.upper() == "BEGIN" and any(l.lstrip().upper().startswith("CREATE TRIGGER") for l in cur):
            in_trigger = True
        if in_trigger:
            if stripped.upper() == "END;":
                in_trigger = False
                out.append("\n".join(cur).rstrip().rstrip(";")); cur = []
            continue
        if not in_dollar and stripped.endswith(";"):
            out.append("\n".join(cur).rstrip().rstrip(";")); cur = []
    if any(l.strip() and not l.strip().startswith("--") for l in cur):
        raise ValueError("SQL script ends inside a statement")
    return out


def ensure_schema(conn, *, postgres: bool) -> None:
    """Create the eligibility tables, trigger and view if missing. Safe to run on every start; never drops data."""
    for stmt in statements(ddl(postgres)):
        if stmt.upper().startswith(("PRAGMA", "BEGIN", "COMMIT")):   # the connection owns these
            continue
        conn.execute(stmt)


def seed(conn, *, postgres: bool) -> int:
    """Load the base data (4 policies, 20 rules) once. Returns the number of rules inserted: 0 when `policy`
    already has rows, so running it again changes nothing. The caller commits."""
    if conn.execute("SELECT COUNT(*) FROM policy").fetchone()[0]:
        return 0
    for stmt in statements((HERE / SEED_FILE).read_text(encoding="utf-8")):
        if stmt.upper() in ("BEGIN", "COMMIT"):
            continue
        conn.execute(stmt)
    return conn.execute("SELECT COUNT(*) FROM policy_rule").fetchone()[0]
