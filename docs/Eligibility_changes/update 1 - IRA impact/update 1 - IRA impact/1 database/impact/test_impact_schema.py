"""Update 1 database tests on SQLite (local). Run from the app's impact/ folder:  python test_impact_schema.py
In-memory database, loaded the way init_db.py does it: eligibility tables + base data (eligibility_schema), impact
tables (impact_schema.ensure_schema), the one-time rule changes (impact_schema.apply_update_1), then a second
"start". Nothing is written to disk. Prints ALL OK.
  argument 1 (optional): the app's eligibility/ folder (default: ../eligibility), holding the REPLACED schema files.
  PVO_APP_DB (optional env): path of a local app SQLite database → also checks the input catalogue, read-only.
PostgreSQL has its own test: test_impact_postgres.sql."""
import json, os, sqlite3, sys, unicodedata
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")   # the messages use → and · (Windows consoles default to cp1252)
HERE = Path(__file__).resolve().parent
ELIG = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE.parent / "eligibility"
sys.path[:0] = [str(HERE), str(ELIG)]
import eligibility_schema as es   # noqa: E402
import impact_schema as im        # noqa: E402

read = lambda name: (HERE / name).read_text(encoding="utf-8")
RUN, LATER = "2026-12-03T10:00:00+00:00", "2026-12-03T11:00:00+00:00"


def one(sql, args=()):
    return con.execute(sql, args).fetchone()[0]


def rejects(label, sql, args=()):
    try:
        con.execute(sql, args)
    except sqlite3.Error as e:
        print(f"ok    rejected: {label}  [{str(e)[:70]}]")
        return
    raise AssertionError(f"accepted: {label}")


def data_section(sql):
    return sql.split("-- ── data (identical in both files) ──")[1].split("-- ── end data ──")[0]


def start(c):
    """What init_db.py's Store does on every start, then commits."""
    es.ensure_schema(c, postgres=False)
    im.ensure_schema(c, postgres=False)
    c.commit()


def new_db():
    c = sqlite3.connect(":memory:")
    c.execute("PRAGMA foreign_keys = ON")
    # stand-ins for the app's tables (only the columns used)
    c.execute("CREATE TABLE asset (asset_id INTEGER PRIMARY KEY, updated_at TEXT)")
    c.execute("CREATE TABLE input (input_id INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE)")
    c.execute("CREATE TABLE input_value (value_id INTEGER PRIMARY KEY, asset_id INTEGER, input_id INTEGER, value TEXT, updated_at TEXT NOT NULL)")
    c.execute("CREATE TABLE input_option (option_id INTEGER PRIMARY KEY, input_id INTEGER, position INTEGER, value TEXT, UNIQUE (input_id, value))")
    c.execute("CREATE TABLE document (document_id INTEGER PRIMARY KEY, asset_id INTEGER REFERENCES asset ON DELETE CASCADE)")   # 001 adds replaced_at
    # the Mode of Administration input as before Update 1 (base option texts)
    c.execute("INSERT INTO input (input_id, id) VALUES (3, 'mode_of_administration_medicare_coverage')")
    c.executemany("INSERT INTO input_option (input_id, position, value) VALUES (3, ?, ?)", list(enumerate(OLD_MODE, 1)))
    return c


OLD_MODE = ["Inpatient (Medicare Part A)", "Outpatient, HCP-administered (Medicare Part B)", "Outpatient, patient-administered (Medicare Part D)"]
NEW_MODE = ["Medicare Part A (e.g., inpatient drugs)",
            "Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))",
            "Medicare Part D (e.g., outpatient, patient-administered drugs)",
            "None of the above"]


print("--- files")
assert data_section(read("001 ira rules sqlite.sql")) == data_section(read("001 ira rules postgres.sql"))
for f in ("001 ira rules postgres.sql", "001 ira rules sqlite.sql", "impact schema postgres.sql", "impact schema sqlite.sql"):
    assert es.statements(read(f)), f
assert "p.rule_kind <> 'calculation'" in es.ddl(False) and "p.rule_kind <> 'calculation'" in es.ddl(True), \
    f"{ELIG} still has the old eligibility schema files: replace them with Update 1's"
print("ok    001 data section identical for PostgreSQL and SQLite; files split into statements; eligibility schema files are Update 1's")

print("--- load like init_db.py: start, --seed-eligibility, --apply-update-1, start again")
con = new_db()
start(con)
try:
    im.apply_update_1(con, postgres=False)
    raise AssertionError("update 1 accepted before the base data")
except RuntimeError as e:
    print(f"ok    refused before the base data  [{e}]")
assert es.seed(con, postgres=False) == 20
con.execute("INSERT INTO asset VALUES (9, ?)", (RUN,))
con.execute("INSERT INTO input_value (asset_id, input_id, value, updated_at) VALUES (9, 3, ?, ?), (9, 3, ?, ?)",
            (json.dumps(OLD_MODE[1]), RUN, json.dumps([OLD_MODE[0], OLD_MODE[2]]), RUN))   # a value and an open conflict
con.commit()
assert im.apply_update_1(con, postgres=False) is True
assert [r[0] for r in con.execute("SELECT value FROM input_option WHERE input_id = 3 ORDER BY position")] == NEW_MODE
assert [json.loads(r[0]) for r in con.execute("SELECT value FROM input_value WHERE asset_id = 9 ORDER BY value_id")] == [NEW_MODE[1], [NEW_MODE[0], NEW_MODE[2]]]
assert one("SELECT count(*) FROM input_value WHERE updated_at <> ?", (RUN,)) == 0
con.execute("DELETE FROM input_value"); con.execute("DELETE FROM asset")
print("ok    Mode of Administration texts mapped in the catalogue (+ 'None of the above'), a stored value and a conflict list; updated_at unchanged")
re = new_db()   # catalogue re-seeded from the new source before 001 ran: the new Part B text is already there
re.executemany("INSERT INTO input_option (input_id, position, value) VALUES (3, ?, ?)", [(4, NEW_MODE[1]), (5, NEW_MODE[3])])
start(re); es.seed(re, postgres=False); re.commit()
assert im.apply_update_1(re, postgres=False) is True
assert sorted(r[0] for r in re.execute("SELECT value FROM input_option WHERE input_id = 3")) == sorted(NEW_MODE)
print("ok    …and when a re-seed already added new texts, the old one is removed and nothing is added twice (no unique error)")
con.commit()
start(con)
assert im.apply_update_1(con, postgres=False) is False
print("ok    applied once; a second --apply-update-1 changes nothing; every-start runs keep working")

rules = {r[0]: r[1:] for r in con.execute("SELECT rule_id, step, rule_kind, version FROM policy_rule WHERE policy_code = 'IRA'")}
assert sorted((s, r) for r, (s, k, v) in rules.items()) == [
    (1, "IRA-ELIG-01"), (2, "IRA-ELIG-02"), (3, "IRA-ELIG-03"), (4, "IRA-ELIG-07"), (5, "IRA-ELIG-04"),
    (6, "IRA-ELIG-05"), (7, "IRA-ELIG-06"), (8, "IRA-IMP-01")], rules
assert {r: v for r, (s, k, v) in rules.items()} == {"IRA-ELIG-01": 1, "IRA-ELIG-02": 2, "IRA-ELIG-03": 1, "IRA-ELIG-04": 3,
                                                   "IRA-ELIG-05": 2, "IRA-ELIG-06": 2, "IRA-ELIG-07": 1, "IRA-IMP-01": 1}
assert one("SELECT version FROM policy_rule WHERE rule_id = 'MFN-ELIG-03'") == 2 and one("SELECT count(*) FROM policy_rule") == 22
prm = lambda rid: json.loads(one("SELECT params FROM policy_rule WHERE rule_id = ?", (rid,)))
assert prm("IRA-ELIG-04")["threshold_usd"] == {"2025": 206680891} and prm("IRA-ELIG-04")["spend_year_offset"] == -1
for rid in ("IRA-ELIG-02", "MFN-ELIG-03"):
    p = prm(rid)
    assert [p["part_a_options"], p["part_b_options"], p["part_d_options"], p["none_options"]] == [[m] for m in NEW_MODE], rid
    assert p["none_fail_text"] == "Excluded: no Medicare Part B or Part D coverage" and not {"part_bd_options", "part_bd_label"} & set(p), rid
assert prm("IRA-IMP-01")["tiers"][0] == {"min_years": 16, "label": "Long-monopoly", "ceiling": 0.40}
assert {"zero_text_generic", "zero_text_window", "zero_text_no_spend"} <= set(prm("IRA-IMP-01"))
print("ok    IRA steps 1–8 (ELIG-07 at 4, ELIG-04/05/06 at 5/6/7, IMP-01 at 8); changed rules raised a version; 22 rules")
p = prm("IRA-ELIG-04")
for y, want in ((2025, 206_680_891), (2026, 212_116_598), (2030, 235_327_114), (2038, 289_645_377)):
    assert round(p["threshold_usd"]["2025"] * (1 + p["threshold_growth_rate"]) ** (y - 2025)) == want
print("ok    IRA threshold by selection year: 2025 $206,680,891 · 2026 $212,116,598 · 2030 $235,327,114 · 2038 $289,645,377")
rejects("unknown rule_kind", "INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text) VALUES ('IRA-IMP-02','IRA',9,'x','formula','x','x')")
rejects("check without fail text", "INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text) VALUES ('IRA-ELIG-08','IRA',9,'x','check','x')")
con.execute("UPDATE policy_rule SET pass_text = pass_text || '' WHERE rule_id = 'IRA-ELIG-01'")
assert one("SELECT version FROM policy_rule WHERE rule_id = 'IRA-ELIG-01'") == 1
print("ok    version trigger works after the rebuild (no change → no new version)")

print("--- 001 is all-or-nothing")
bad = new_db()
start(bad)
es.seed(bad, postgres=False)
bad.execute("INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text) VALUES ('IRA-ELIG-07','IRA',9,'x','check','x','x')")
bad.commit()
before = bad.execute("SELECT group_concat(rule_id || step || version || params, '|') FROM (SELECT * FROM policy_rule ORDER BY rule_id)").fetchone()[0]
try:
    im.apply_update_1(bad, postgres=False)
    raise AssertionError("conflicting IRA-ELIG-07 accepted")
except sqlite3.Error as e:
    bad.rollback()
    print(f"ok    failed on a conflicting IRA-ELIG-07  [{str(e)[:60]}]")
assert bad.execute("SELECT group_concat(rule_id || step || version || params, '|') FROM (SELECT * FROM policy_rule ORDER BY rule_id)").fetchone()[0] == before
assert bad.execute("SELECT count(*) FROM sqlite_master WHERE name IN ('eligibility_outdated', 'impact_outdated', 'policy_rule_version')").fetchone()[0] == 3
assert bad.execute("SELECT count(*) FROM sqlite_master WHERE name = 'policy_rule_new'").fetchone()[0] == 0
assert [r[0] for r in bad.execute("SELECT value FROM input_option WHERE input_id = 3 ORDER BY position")] == OLD_MODE
print("ok    …rolled back completely: rules, views and trigger as before, no half-built table")

print("--- results and outdated views")
con.execute("INSERT INTO asset VALUES (1, ?), (2, ?)", (RUN, RUN))
elig_checks = [{"rule_id": r, "rule_version": v, "state": "pass", "display_text": "x"}
               for r, (s, k, v) in sorted(rules.items(), key=lambda x: x[1][0]) if k != "calculation"]
con.execute("INSERT INTO eligibility_result (asset_id, policy_code, status, in_scope_since, checks, evaluated_at) VALUES (1, 'IRA', 'in_scope', 2036, ?, ?)",
            (json.dumps(elig_checks), RUN))
assert one("SELECT count(*) FROM eligibility_outdated") == 0
print("ok    eligibility result with the 7 IRA checks is current after a restart (IRA-IMP-01 is not 'rule added')")
by_year = json.dumps([{"year": 2028 + k} for k in range(15)])
versions = json.dumps({r: v for r, (s, k, v) in rules.items()})
ins = "INSERT INTO impact_result (asset_id, policy_code, status, lifetime_at_risk_usd, lifetime_pct, summary, by_year, rule_versions, evaluated_at) VALUES (?,?,?,?,?,?,?,?,?)"
con.execute(ins, (1, "IRA", "calculated", 446955093.83, 0.0601, '{"tier": "Short-monopoly"}', by_year, versions, RUN))
assert one("SELECT count(*) FROM impact_outdated") == 0
print("ok    impact result of the same run is current")
# not in scope: rule_versions still lists EVERY IRA rule (IRA-IMP-01 too), else 'rule added' would flag it forever
con.execute("INSERT INTO asset VALUES (3, ?)", (RUN,))
con.execute("INSERT INTO eligibility_result (asset_id, policy_code, status, checks, evaluated_at) VALUES (3, 'IRA', 'not_in_scope', ?, ?)",
            (json.dumps(elig_checks), RUN))
con.execute(ins, (3, "IRA", "not_in_scope", None, None, '{"reason": "x"}', "[]", versions, RUN))
assert one("SELECT count(*) FROM impact_outdated") == 0
con.execute(ins.replace("INSERT", "INSERT OR REPLACE"), (3, "IRA", "not_in_scope", None, None, "{}", "[]",
            json.dumps({r: v for r, (s, k, v) in rules.items() if k != "calculation"}), RUN))
assert [r for r in con.execute("SELECT reason FROM impact_outdated")] == [("rule added",)]
con.execute("DELETE FROM asset WHERE asset_id = 3")
print("ok    a not-in-scope result listing every IRA rule is current; one missing IRA-IMP-01 is flagged 'rule added'")
rejects("second result for the same asset/scenario/policy", ins, (1, "IRA", "not_in_scope", None, None, "{}", "[]", versions, RUN))
rejects("calculated without a lifetime", ins, (2, "IRA", "calculated", None, None, "{}", by_year, versions, RUN))
rejects("calculated with 14 years", ins, (2, "IRA", "calculated", 1, 0.1, "{}", json.dumps([{}] * 14), versions, RUN))
rejects("not in scope with a lifetime", ins, (2, "IRA", "not_in_scope", 1, 0.1, "{}", "[]", versions, RUN))
rejects("share above 100%", ins, (2, "IRA", "calculated", 1, 1.5, "{}", by_year, versions, RUN))
rejects("empty rule_versions", ins, (2, "IRA", "not_in_scope", None, None, "{}", "[]", "{}", RUN))
con.execute("UPDATE policy_rule SET params = json_set(params, '$.non_famp_discount', 0.25) WHERE rule_id = 'IRA-IMP-01'")
assert [r for r in con.execute("SELECT reason FROM impact_outdated")] == [("rule changed",)]
assert one("SELECT count(*) FROM eligibility_outdated") == 0
print("ok    an IRA-IMP-01 change flags the impact result only ('rule changed'); eligibility stays current")
con.execute("UPDATE impact_result SET rule_versions = json_set(rule_versions, '$.\"IRA-IMP-01\"', 2)")
con.execute("UPDATE eligibility_result SET evaluated_at = ?", (LATER,))
assert [r for r in con.execute("SELECT reason FROM impact_outdated")] == [("eligibility re-run",)]
con.execute("UPDATE impact_result SET evaluated_at = ?", (LATER,))
con.execute("UPDATE asset SET updated_at = '2026-12-03T12:00:00+00:00' WHERE asset_id = 1")
assert sorted(r[0] for r in con.execute("SELECT reason FROM impact_outdated")) == ["asset changed"]
print("ok    'eligibility re-run' when the times differ; eligibility reasons pass through ('asset changed')")

print("--- past assessments (read-only)")
snap = json.dumps({"inputs": [], "documents": [{"document_id": 10}], "eligibility": [{"policy_code": "IRA"}], "impact": [], "rules": []})
con.execute("INSERT INTO document (document_id, asset_id) VALUES (10, 1)")
con.execute("INSERT INTO assessment (asset_id, label, assessed_at, kept_at, kept_by, snapshot) VALUES (1, 'assessed', ?, ?, 'u-42', ?)", (RUN, LATER, snap))
con.execute("INSERT INTO assessment_document (assessment_id, document_id) VALUES (1, 10)")
con.execute("INSERT INTO assessment (asset_id, label, kept_at, kept_by, snapshot) VALUES (1, 'data_only', ?, 'u-42', ?)",
            (LATER, json.dumps({"inputs": [{}], "documents": [], "eligibility": [], "impact": [], "rules": []})))
empty = json.dumps({"inputs": [], "documents": [], "eligibility": [], "impact": [], "rules": []})
rejects("assessed without results", "INSERT INTO assessment (asset_id, label, assessed_at, kept_at, kept_by, snapshot) VALUES (1, 'assessed', ?, ?, 'u', ?)", (RUN, LATER, empty))
rejects("snapshot missing 'rules'", "INSERT INTO assessment (asset_id, label, kept_at, kept_by, snapshot) VALUES (1, 'data_only', ?, 'u', ?)",
        (LATER, json.dumps({"inputs": [], "documents": [], "eligibility": [], "impact": []})))
rejects("data only with an assessed time", "INSERT INTO assessment (asset_id, label, assessed_at, kept_at, kept_by, snapshot) VALUES (1, 'data_only', ?, ?, 'u', ?)", (RUN, LATER, empty))
rejects("editing a past assessment", "UPDATE assessment SET label = 'data_only', assessed_at = NULL WHERE assessment_id = 1")
rejects("deleting a past assessment", "DELETE FROM assessment WHERE assessment_id = 1")
rejects("unlinking its document", "DELETE FROM assessment_document")
rejects("deleting a document a past assessment used", "DELETE FROM document WHERE document_id = 10")
assert one("SELECT count(*) FROM document") == 1
con.execute("UPDATE document SET replaced_at = ? WHERE document_id = 10", (LATER,))   # re-upload into its slot
con.execute("INSERT INTO document (document_id, asset_id) VALUES (11, 1)")
assert one("SELECT count(*) FROM document WHERE asset_id = 1 AND replaced_at IS NULL") == 1
print("ok    re-uploading a used document keeps it as replaced (replaced_at); the slot shows only the new one")
con.execute("DELETE FROM asset WHERE asset_id = 1")
assert [one(f"SELECT count(*) FROM {t}") for t in ("assessment", "assessment_document", "document", "impact_result", "eligibility_result")] == [0] * 5
print("ok    deleting the asset removes its assessments, links, documents and results")

print("--- the app's input catalogue (PVO_APP_DB, read-only)")
APP_DB = os.environ.get("PVO_APP_DB")
if not APP_DB:
    print("skip  PVO_APP_DB not set")
else:
    app = sqlite3.connect(f"file:{Path(APP_DB).resolve().as_posix()}?mode=ro", uri=True)
    import re as rx   # ("re" is a connection name above)
    def norm(t):   # U1-26: NFKC, case-insensitive, any dash → "-", spaces trimmed and collapsed
        t = unicodedata.normalize("NFKC", str(t)).casefold()
        return rx.sub(r"\s+", " ", rx.sub("[‐-―−]", "-", t)).strip()
    raw = lambda i: [r[0] for r in app.execute("SELECT o.value FROM input_option o JOIN input n USING (input_id) WHERE n.id = ?", (i,))]
    OPTION_PARAMS = [   # the U1-26 table (2 eligibility changes.md): every option-text parameter after Update 1
        ("IRA-ELIG-02", "part_a_options part_b_options part_d_options none_options", "mode_of_administration_medicare_coverage"),
        ("MFN-ELIG-03", "part_a_options part_b_options part_d_options none_options", "mode_of_administration_medicare_coverage"),
        ("IRA-ELIG-03", "non_orphan_value", "fda_orphan_drug_designation"),
        ("MFN-ELIG-07", "non_orphan_value", "fda_orphan_drug_designation"),
        ("IRA-ELIG-07", "excluded_modalities", "therapeutic_modality"),
        ("MFN-ELIG-06", "excluded_modalities", "therapeutic_modality"),
        ("IRA-ELIG-05", "small_molecule_value", "therapeutic_modality"),
        ("MFN-ELIG-01", "us_markets eu_markets", "launch_markets"),
        ("MFN-ELIG-05", "excluded_classes", "therapeutic_class"),
        ("JCA-SCOPE-01", "cancer_values", "indicated_in_the_treatment_of_cancer"),
        ("JCA-SCOPE-02", "atmp_modalities", "therapeutic_modality"),
        ("JCA-SCOPE-03", "orphan_values", "ema_orphan_designation"),
    ]
    bad_opts, n_keys = [], 0
    for rid, keys, inp in OPTION_PARAMS:
        have = {norm(o) for o in raw(inp)}
        for key in keys.split():
            n_keys += 1
            vals = prm(rid)[key]
            bad_opts += [(rid, key, x) for x in ([vals] if isinstance(vals, str) else vals) if norm(x) not in have]
    assert not bad_opts, f"parameter values not in the app's options (update the catalogue): {bad_opts}"
    clash = [i for i in {inp for _, _, inp in OPTION_PARAMS} if len(raw(i)) != len({norm(o) for o in raw(i)})]
    assert not clash, f"two options of one input are the same after normalising (U1-26): {clash}"
    print(f"ok    all {n_keys} option-text parameters match the app's options after normalising; no two options collide (U1-26)")
    app.close()
print("ALL OK")
