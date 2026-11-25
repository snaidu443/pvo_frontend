"""Tests for the eligibility tables and base data on SQLite (local). Run: python test_eligibility_schema.py
In-memory database with stand-in app tables; nothing is written to disk. Prints ALL OK.
PostgreSQL (production) has its own test: test_eligibility_postgres.sql."""
import json, sqlite3
from pathlib import Path

HERE = Path(__file__).parent
DDL = (HERE / "eligibility schema sqlite.sql").read_text(encoding="utf-8")
SEED = (HERE / "eligibility seed data.sql").read_text(encoding="utf-8")
T0, RUN, LATER = "2026-11-25T09:00:00+00:00", "2026-11-25T10:00:00+00:00", "2026-11-25T11:00:00+00:00"


def one(con, sql, args=()):
    return con.execute(sql, args).fetchone()[0]


def rejects(label, fn):
    try:
        fn()
    except sqlite3.Error as e:
        print(f"ok    rejected: {label}  [{str(e)[:70]}]")
        return
    raise AssertionError(f"accepted: {label}")


con = sqlite3.connect(":memory:", isolation_level=None)    # autocommit: the seed file runs its own transaction
con.execute("PRAGMA foreign_keys = ON")
# stand-ins for the app's tables (only the columns eligibility uses)
con.execute("CREATE TABLE asset (asset_id INTEGER PRIMARY KEY, updated_at TEXT)")
con.execute("CREATE TABLE input (input_id INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE)")
con.execute("INSERT INTO input VALUES (7, 'payer_mix_medicare'), (8, 'competitor_phase_of_development')")   # one eligibility input, one not
con.execute("CREATE TABLE input_value (value_id INTEGER PRIMARY KEY, asset_id INTEGER, input_id INTEGER, updated_at TEXT NOT NULL)")
con.executescript(DDL)
con.executescript(DDL)                                       # table definitions are safe to re-run

print("--- base data (one-time seed)")
con.executescript(SEED)
counts = (one(con, "SELECT count(*) FROM policy"), one(con, "SELECT sum(json_array_length(sources)) FROM policy"),
          one(con, "SELECT count(*) FROM policy_rule"), one(con, "SELECT count(*) FROM policy_rule, json_each(policy_rule.params)"))
assert counts == (4, 17, 20, 41), counts
assert [r[0] for r in con.execute("SELECT policy_code || ':' || count(*) FROM policy_rule GROUP BY policy_code ORDER BY policy_code")] == \
       ["EU-GPL:2", "IRA:6", "JCA:5", "MFN:7"]
assert one(con, "SELECT max(version) FROM policy_rule") == 1
print("ok    4 policies, 17 source links, 20 rules (IRA 6, MFN 7, JCA 5, EU-GPL 2), 41 parameter keys, all version 1")

try:
    con.executescript(SEED)
    raise AssertionError("second seed run was accepted")
except sqlite3.IntegrityError as e:
    if con.in_transaction:
        con.execute("ROLLBACK")
    print(f"ok    a second run of the seed fails  [{e}]")
assert (one(con, "SELECT count(*) FROM policy_rule"), one(con, "SELECT max(version) FROM policy_rule")) == (20, 1)
print("ok    …and changes nothing (still 20 rules, all version 1)")

prm = lambda rid: json.loads(one(con, "SELECT params FROM policy_rule WHERE rule_id = ?", (rid,)))
for rid in ("IRA-ELIG-02", "MFN-ELIG-03"):
    kind, fail = con.execute("SELECT rule_kind, fail_text FROM policy_rule WHERE rule_id = ?", (rid,)).fetchone()
    assert (kind, fail) == ("check", "Excluded: inpatient (Medicare Part A)") and prm(rid)["part_a_options"] == ["Inpatient (Medicare Part A)"]
print("ok    inpatient (Medicare Part A) is Not met for IRA (IRA-ELIG-02) and MFN (MFN-ELIG-03)")
assert prm("MFN-ELIG-01")["eu_markets"] == ["Germany", "France", "Spain", "Italy", "Other EU markets"]
print("ok    MFN-ELIG-01 uses the v11 launch countries (Japan and UK count as neither US nor EU)")

print("--- version trigger (later manual changes)")
con.execute("UPDATE policy_rule SET params = json_set(params, '$.threshold_growth_rate', 0.03) WHERE rule_id = 'IRA-ELIG-04'")
con.execute("UPDATE policy_rule SET pass_text = pass_text WHERE rule_id = 'IRA-ELIG-01'")         # no real change
assert dict(con.execute("SELECT rule_id, version FROM policy_rule WHERE version > 1").fetchall()) == {"IRA-ELIG-04": 2}
print("ok    changing a parameter raises only that rule's version (IRA-ELIG-04 → 2); a no-op update does not")
con.execute("UPDATE policy_rule SET params = json_set(params, '$.threshold_growth_rate', 0.0263), version = 1 WHERE rule_id = 'IRA-ELIG-04'")
assert one(con, "SELECT version FROM policy_rule WHERE rule_id = 'IRA-ELIG-04'") == 1
print("ok    a script that sets version itself is not overridden (reset to 1)")

print("--- database constraints (each must be rejected)")
ins = "INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text,fail_text) VALUES (?,?,?,?,?,?,?)"
rejects("params not a JSON object", lambda: con.execute("UPDATE policy_rule SET params = '[1]' WHERE rule_id = 'IRA-ELIG-01'"))
rejects("empty source list", lambda: con.execute("UPDATE policy SET sources = '[]' WHERE policy_code = 'IRA'"))
rejects("bad rule_id format", lambda: con.execute(ins, ("IRA-1", "IRA", 9, "n", "check", "p", "f")))
rejects("check rule without fail_text", lambda: con.execute(ins, ("IRA-ELIG-09", "IRA", 9, "n", "check", "p", None)))
rejects("two rules on the same step", lambda: con.execute(ins, ("IRA-ELIG-09", "IRA", 1, "n", "check", "p", "f")))
rejects("rule for unknown policy", lambda: con.execute(ins, ("XYZ-ELIG-01", "XYZ", 1, "n", "check", "p", "f")))
con.execute("INSERT INTO asset VALUES (1, ?)", (T0,))
con.execute("INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (1, 7, ?)", (T0,))   # inputs written before the run
res = "INSERT INTO eligibility_result (asset_id,policy_code,status,in_scope_since,tier,checks,computed,evaluated_at) VALUES (?,?,?,?,?,?,?,?)"
ok_check = '[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"pass","display_text":"Yes"}]'
rejects("result for unknown asset", lambda: con.execute(res, (99, "IRA", "not_in_scope", None, None, ok_check, "{}", RUN)))
rejects("in scope without since year", lambda: con.execute(res, (1, "IRA", "in_scope", None, None, ok_check, "{}", RUN)))
rejects("tier on a non-EU-GPL policy", lambda: con.execute(res, (1, "IRA", "in_scope", 2041, "full", ok_check, "{}", RUN)))
rejects("checks not a list", lambda: con.execute(res, (1, "MFN", "not_in_scope", None, None, "{}", "{}", RUN)))
rejects("empty checks list", lambda: con.execute(res, (1, "MFN", "not_in_scope", None, None, "[]", "{}", RUN)))
rejects("result without evaluated_at", lambda: con.execute(
    "INSERT INTO eligibility_result (asset_id,policy_code,status,checks) VALUES (1,'MFN','not_in_scope',?)", (ok_check,)))

print("--- realistic run: a complete set of checks for every policy (synthetic ids)")
rules = con.execute("SELECT rule_id, policy_code, step, version, pass_text, fail_text FROM policy_rule ORDER BY policy_code, step").fetchall()
def checks(policy, state_of, indications=(None,)):
    out = []
    for ind in indications:
        for rid, pol, step, ver, ptxt, ftxt in rules:
            if pol != policy:
                continue
            st = state_of(step, ind)
            item = {"rule_id": rid, "rule_version": ver, "state": st}
            if ind is not None:
                item["indication_id"] = ind
            if st != "not_evaluated":
                item["display_text"] = ptxt if st == "pass" else (ftxt or "Not met")
            out.append(item)
    return json.dumps(out)
con.execute(res, (1, "IRA", "in_scope", 2041, None, checks("IRA", lambda s, i: "pass"), '{"selection_year":2041}', RUN))
con.execute(res, (1, "MFN", "not_in_scope", None, None,
                  checks("MFN", lambda s, i: "pass" if s < 3 else "not_met" if s == 3 else "not_evaluated"), "{}", RUN))
con.execute(res, (1, "JCA", "in_scope", 2029, None,
                  checks("JCA", lambda s, i: "pass" if (i == 12 and s == 1) else "not_met", indications=(11, 12)),
                  '{"indications":[{"indication_id":11,"status":"not_in_scope"},{"indication_id":12,"status":"in_scope","in_scope_since":2029}]}', RUN))
con.execute(res, (1, "EU-GPL", "in_scope", 2028, "partial", checks("EU-GPL", lambda s, i: "pass" if s == 1 else "not_evaluated"), "{}", RUN))
rejects("second IRA row for the asset", lambda: con.execute(res, (1, "IRA", "not_in_scope", None, None, ok_check, "{}", RUN)))
steps = one(con, "SELECT group_concat(json_extract(c.value,'$.rule_id') || '=' || json_extract(c.value,'$.state'), ', ') "
                 "FROM eligibility_result r, json_each(r.checks) c WHERE r.policy_code = 'MFN'")
assert steps.startswith("MFN-ELIG-01=pass, MFN-ELIG-02=pass, MFN-ELIG-03=not_met, MFN-ELIG-04=not_evaluated"), steps
print("ok    4 result rows (IRA 6, MFN 7, JCA 5 × 2 indications, EU-GPL 2 check items); MFN stops at the inpatient check")
sc = "INSERT INTO eligibility_result (asset_id,scenario_id,policy_code,status,in_scope_since,tier,checks,computed,evaluated_at) VALUES (?,?,?,?,?,?,?,?,?)"
con.execute(sc, (1, 5, "IRA", "in_scope", 2042, None, checks("IRA", lambda s, i: "pass"), '{"scenario":"US launch +1 year"}', RUN))
rejects("second IRA row for saved scenario 5", lambda: con.execute(sc, (1, 5, "IRA", "not_in_scope", None, None, ok_check, "{}", RUN)))
assert one(con, "SELECT count(*) FROM eligibility_result WHERE asset_id = 1") == 5
print("ok    a saved scenario stores its own result rows next to the real ones (R21)")

print("--- re-assessment flag (eligibility_outdated): each reason appears, then clears")
reasons = lambda: sorted(r[0] for r in con.execute("SELECT reason FROM eligibility_outdated WHERE asset_id = 1 AND scenario_id IS NULL"))
scen = lambda: sorted(r[0] for r in con.execute("SELECT reason FROM eligibility_outdated WHERE asset_id = 1 AND scenario_id = 5"))
assert reasons() == [] and scen() == [], (reasons(), scen())
print("ok    nothing flagged right after the run (real result and saved scenario)")

con.execute("UPDATE policy_rule SET fail_text = fail_text || '.' WHERE rule_id = 'IRA-ELIG-04'")    # trigger raises the version
assert reasons() == ["rule changed"] and scen() == ["rule changed"], (reasons(), scen())
con.execute("UPDATE policy_rule SET fail_text = rtrim(fail_text, '.'), version = 1 WHERE rule_id = 'IRA-ELIG-04'")
print("ok    rule changed   → flagged")

saved = con.execute("SELECT * FROM policy_rule WHERE rule_id = 'JCA-SCOPE-05'").fetchone()
con.execute("DELETE FROM policy_rule WHERE rule_id = 'JCA-SCOPE-05'")
assert reasons() == ["rule removed"], reasons()
con.execute(f"INSERT INTO policy_rule VALUES ({','.join('?' * len(saved))})", saved)
print("ok    rule removed   → flagged")

con.execute(ins, ("IRA-ELIG-07", "IRA", 7, "New check", "check", "p", "f"))
assert reasons() == ["rule added"], reasons()
con.execute("DELETE FROM policy_rule WHERE rule_id = 'IRA-ELIG-07'")
print("ok    rule added     → flagged")

con.execute("INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (1, 8, ?)", (LATER,))   # competitor input
assert reasons() == [], reasons()
print("ok    a change to an input eligibility does not read is NOT flagged (R18)")
con.execute("INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (1, 7, ?)", (LATER,))   # Payer Mix
assert reasons() == ["inputs changed"] and scen() == ["inputs changed"], (reasons(), scen())
con.execute("DELETE FROM input_value WHERE updated_at = ?", (LATER,))
print("ok    inputs changed → flagged")

con.execute("UPDATE asset SET updated_at = ? WHERE asset_id = 1", (LATER,))
assert reasons() == ["asset changed"], reasons()
print("ok    asset changed  → flagged (the app stamps it when indications change or values are cleared)")

con.execute("UPDATE eligibility_result SET evaluated_at = ? WHERE asset_id = 1 AND scenario_id IS NULL", ("2026-11-25T12:00:00+00:00",))   # re-run real inputs
assert reasons() == [] and scen() == ["asset changed"], (reasons(), scen())
print("ok    re-running the real inputs clears their flag; the saved scenario stays flagged until it is re-run (R21)")

con.execute("DELETE FROM asset WHERE asset_id = 1")
assert one(con, "SELECT count(*) FROM eligibility_result") == 0
print("ok    deleting the asset deletes its results")

print("--- engine-style read")
p = prm("IRA-ELIG-04")
base = max(int(y) for y in p["threshold_usd"])
for y, want in ((2026, 206_680_891), (2030, 229_296_614), (2038, 282_222_914)):
    assert round(p["threshold_usd"][str(base)] * (1 + p["threshold_growth_rate"]) ** (y - base)) == want
print("ok    IRA threshold 2026 $206,680,891 · 2030 $229,296,614 · 2038 $282,222,914")

print("--- match against the app's input catalogue (applicaiton db/app_db.sqlite, read-only)")
APP_DB = HERE.parent / "applicaiton db" / "app_db.sqlite"
if not APP_DB.exists():
    print("skip  app database not found")
else:
    app = sqlite3.connect(f"file:{APP_DB.resolve().as_posix()}?mode=ro", uri=True)
    # every input the engine reads (analysis §8): id → (level, kind)
    INPUTS = {
        "launch_markets": ("indication", "multi_select"), "payer_mix_medicare": ("indication", "percent"),
        "mode_of_administration_medicare_coverage": ("asset", "select"), "fda_orphan_drug_designation": ("indication", "select"),
        "expected_usa_yoy_revenue_year_1_15": ("indication", "series"), "size_of_usa_yoy_addressable_population_year_1_15": ("indication", "series"),
        "expected_usa_yoy_market_share_year_1_15": ("indication", "series"), "average_treatment_duration": ("indication", "number"),
        "expected_yoy_wac_pricing_opportunity_year_1_15": ("asset", "series"), "us_launch_timing": ("indication", "year_month"),
        "us_fda_approval_timing": ("indication", "year_month"), "usa_patent_expiry_date": ("asset", "year"),
        "usa_end_of_regulatory_exclusivity_period": ("asset", "number"), "therapeutic_modality": ("asset", "select"),
        "therapeutic_class": ("asset", "select"), "indicated_in_the_treatment_of_cancer": ("indication", "select"),
        "eu_maa_submission_timing": ("indication", "year_month"), "ema_orphan_designation": ("indication", "select"),
        "eu_ema_approval_timing": ("indication", "year"), "eu_launch_timing": ("indication", "year"),
    }
    cat = {r[0]: (r[1], r[2]) for r in app.execute("SELECT id, level, kind FROM input")}
    wrong = {i: cat.get(i) for i, want in INPUTS.items() if cat.get(i) != want}
    assert not wrong, f"input catalogue differs: {wrong}"
    print(f"ok    all {len(INPUTS)} inputs exist with the expected level and kind")
    # every parameter that holds option values must use the app's exact option text
    opts = lambda i: {r[0] for r in app.execute("SELECT o.value FROM input_option o JOIN input n USING (input_id) WHERE n.id = ?", (i,))}
    OPTION_PARAMS = [
        ("IRA-ELIG-02", "part_a_options", "mode_of_administration_medicare_coverage"),
        ("IRA-ELIG-02", "part_b_options", "mode_of_administration_medicare_coverage"),
        ("IRA-ELIG-02", "part_d_options", "mode_of_administration_medicare_coverage"),
        ("MFN-ELIG-03", "part_a_options", "mode_of_administration_medicare_coverage"),
        ("MFN-ELIG-03", "part_b_options", "mode_of_administration_medicare_coverage"),
        ("MFN-ELIG-03", "part_d_options", "mode_of_administration_medicare_coverage"),
        ("IRA-ELIG-03", "non_orphan_value", "fda_orphan_drug_designation"),
        ("MFN-ELIG-07", "non_orphan_value", "fda_orphan_drug_designation"),
        ("IRA-ELIG-05", "small_molecule_value", "therapeutic_modality"),
        ("MFN-ELIG-06", "excluded_modalities", "therapeutic_modality"),
        ("JCA-SCOPE-02", "atmp_modalities", "therapeutic_modality"),
        ("MFN-ELIG-01", "us_markets", "launch_markets"),
        ("MFN-ELIG-01", "eu_markets", "launch_markets"),
        ("MFN-ELIG-05", "excluded_classes", "therapeutic_class"),
        ("JCA-SCOPE-01", "cancer_values", "indicated_in_the_treatment_of_cancer"),
        ("JCA-SCOPE-03", "orphan_values", "ema_orphan_designation"),
    ]
    bad = []
    for rid, key, inp in OPTION_PARAMS:
        v = prm(rid)[key]
        bad += [(rid, key, x) for x in ([v] if isinstance(v, str) else v) if x not in opts(inp)]
    assert not bad, f"parameter values not in the app's options: {bad}"
    assert "Unknown" in opts("therapeutic_class") and "Uncertain" in opts("indicated_in_the_treatment_of_cancer")
    print(f"ok    all {len(OPTION_PARAMS)} option-valued parameters use the app's exact option texts")
    app.close()
print("--- through eligibility_schema.py, the way init_db.py loads it (E1, E2)")
import eligibility_schema as es
db2 = sqlite3.connect(":memory:")
db2.execute("PRAGMA foreign_keys = ON")
db2.execute("CREATE TABLE asset (asset_id INTEGER PRIMARY KEY, updated_at TEXT)")
db2.execute("CREATE TABLE input (input_id INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE)")
db2.execute("CREATE TABLE input_value (value_id INTEGER PRIMARY KEY, asset_id INTEGER, input_id INTEGER, updated_at TEXT NOT NULL)")
es.ensure_schema(db2, postgres=False)
es.ensure_schema(db2, postgres=False)                       # every start
assert es.seed(db2, postgres=False) == 20 and es.seed(db2, postgres=False) == 0
db2.commit()
assert (one(db2, "SELECT count(*) FROM policy_rule"), one(db2, "SELECT count(*) FROM eligibility_outdated")) == (20, 0)
assert len(es.statements(es.ddl(True))) == len([l for l in es.ddl(True).splitlines() if l.startswith(("CREATE", "DROP"))])
print("ok    ensure_schema runs twice without harm; seed loads 20 rules once, then 0; statement splitting matches both files")
print("ALL OK")
