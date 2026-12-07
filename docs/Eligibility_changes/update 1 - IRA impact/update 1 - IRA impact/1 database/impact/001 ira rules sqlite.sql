-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Update 1 · 001 · one-time rule changes · SQLite (local development)   3 Dec 2026, revised 7 Dec 2026
-- Same changes as "001 ira rules postgres.sql": U1-01, U1-02, U1-03, U1-04, U1-05 (see CHANGELOG.md).
-- Run ONCE on a database that has the eligibility tables and base data:  python db/init_db.py --apply-update-1
-- (by hand: sqlite3 -bail <db> < "001 ira rules sqlite.sql", then start the app once so ensure_schema re-creates the views).
-- SQLite cannot change a CHECK, so policy_rule is rebuilt with its rows and versions; the two views that read it are
-- dropped first (SQLite refuses the rename otherwise) and re-created by ensure_schema. Requires PRAGMA foreign_keys = ON.
-- A second run by hand fails on the IRA-ELIG-07 primary key and changes nothing.
-- ════════════════════════════════════════════════════════════════════════════

BEGIN;

DROP VIEW IF EXISTS impact_outdated;
DROP VIEW IF EXISTS eligibility_outdated;

-- U1-01 · rule_kind 'calculation'
CREATE TABLE policy_rule_new (
  rule_id     TEXT    PRIMARY KEY CHECK (rule_id GLOB '[A-Z]*-[A-Z]*-[0-9][0-9]'),
  policy_code TEXT    NOT NULL REFERENCES policy (policy_code),
  step        INTEGER NOT NULL CHECK (step > 0),
  rule_name   TEXT    NOT NULL,
  rule_kind   TEXT    NOT NULL CHECK (rule_kind IN ('check','information','trigger','window','calculation')),
  pass_text   TEXT    NOT NULL,
  fail_text   TEXT,
  params      TEXT    NOT NULL DEFAULT '{}' CHECK (json_valid(params) AND json_type(params) = 'object'),
  version     INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  UNIQUE (policy_code, step),
  CHECK (rule_kind IN ('information','window','calculation') OR fail_text IS NOT NULL)
);
INSERT INTO policy_rule_new (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text, params, version)
  SELECT rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text, params, version FROM policy_rule;
DROP TABLE policy_rule;
ALTER TABLE policy_rule_new RENAME TO policy_rule;

-- the version trigger went with the old table; needed before the updates below (same as "eligibility schema sqlite.sql")
CREATE TRIGGER IF NOT EXISTS policy_rule_version
AFTER UPDATE OF policy_code, step, rule_name, rule_kind, pass_text, fail_text, params ON policy_rule
WHEN (NEW.policy_code, NEW.step, NEW.rule_name, NEW.rule_kind, NEW.pass_text, NEW.fail_text, NEW.params)
     IS NOT (OLD.policy_code, OLD.step, OLD.rule_name, OLD.rule_kind, OLD.pass_text, OLD.fail_text, OLD.params)
     AND NEW.version = OLD.version
BEGIN
  UPDATE policy_rule SET version = OLD.version + 1 WHERE rule_id = NEW.rule_id;
END;

-- ── data (identical in both files) ──
-- U1-02 · IRA threshold keyed by selection year 2025 (same value; it applies to the spend of 2024, the year before)
UPDATE policy_rule SET params = '{"threshold_usd": {"2025": 206680891}, "threshold_growth_rate": 0.0263, "spend_year_offset": -1, "duration_cap_months": 12, "note_outside_forecast": "Selection year is outside the 15-year forecast"}'
 WHERE rule_id = 'IRA-ELIG-04';
-- U1-04 · Mode of Administration options (primary coverage): Part A / B / D texts; "None of the above" → Not met, none_fail_text
UPDATE policy_rule SET params = '{"part_a_options": ["Medicare Part A (e.g., inpatient drugs)"], "part_b_options": ["Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))"], "part_d_options": ["Medicare Part D (e.g., outpatient, patient-administered drugs)"], "none_options": ["None of the above"], "none_fail_text": "Excluded: no Medicare Part B or Part D coverage"}'
 WHERE rule_id = 'IRA-ELIG-02';
-- U1-04 · same options for MFN (the input is shared): Part A / B / D texts and "None of the above" → Not met
UPDATE policy_rule SET params = '{"part_a_options": ["Medicare Part A (e.g., inpatient drugs)"], "part_b_options": ["Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))"], "part_d_options": ["Medicare Part D (e.g., outpatient, patient-administered drugs)"], "part_b_model": "GLOBE", "part_d_model": "GUARD", "none_options": ["None of the above"], "none_fail_text": "Excluded: no Medicare Part B or Part D coverage"}'
 WHERE rule_id = 'MFN-ELIG-03';
-- U1-03 · plasma-derived exclusion at step 4: move steps 6 → 7, 5 → 6, 4 → 5 (highest first: (policy_code, step) is unique)
UPDATE policy_rule SET step = 7 WHERE rule_id = 'IRA-ELIG-06';
UPDATE policy_rule SET step = 6 WHERE rule_id = 'IRA-ELIG-05';
UPDATE policy_rule SET step = 5 WHERE rule_id = 'IRA-ELIG-04';
INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text, params) VALUES
 -- U1-03 · IRA-ELIG-07 · Not plasma-derived
 ('IRA-ELIG-07', 'IRA', 4, 'Not plasma-derived', 'check',
  'Not plasma-derived ({modality})',
  'Excluded: {modality}',
  '{"excluded_modalities": ["Biologic – plasma-derived"]}'),
 -- U1-05 · IRA-IMP-01 · MFP price factor (impact settings; not an eligibility check)
 ('IRA-IMP-01', 'IRA', 8, 'MFP price factor', 'calculation',
  '{tier} ({years} years since first approval) · ceiling {ceiling}% of non-FAMP · MFP price factor {factor}',
  NULL,
  '{"non_famp_discount": 0.20, "tier_reference": "mfp_year_jan1", "tiers": [{"min_years": 16, "label": "Long-monopoly", "ceiling": 0.40}, {"min_years": 12, "label": "Extended-monopoly", "ceiling": 0.65}, {"min_years": 0, "label": "Short-monopoly", "ceiling": 0.75}], "zero_text_generic": "Generic / biosimilar entry ({generic_year}) before MFP applies (Jan {mfp_year})", "zero_text_window": "MFP applies (Jan {mfp_year}) after the 15-year forecast (ends {last_year})", "zero_text_no_spend": "No Medicare spend from MFP application (Jan {mfp_year}) to generic / biosimilar entry ({generic_year})"}');
-- ── end data ──

COMMIT;
