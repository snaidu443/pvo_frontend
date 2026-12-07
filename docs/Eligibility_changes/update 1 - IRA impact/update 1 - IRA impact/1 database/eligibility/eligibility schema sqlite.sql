-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Eligibility page · table definitions · SQLite (local development only)   23 Nov 2026 · Update 1 (3 Dec 2026)
-- UPDATE 1 replaces the file of the same name in the app's eligibility/ folder. Two changes, marked "U1-01":
--   policy_rule.rule_kind also allows 'calculation' (impact settings, no fail text), and eligibility_outdated's
--   'rule added' ignores calculation rules. This file runs on every start (it re-creates the view), so the old copy
--   would put the old view back: replace it. Existing databases: "impact/001 ira rules sqlite.sql".
-- Same tables and columns as "eligibility schema postgres.sql" (production). SQLite cannot check
-- inside JSON lists, so the per-item checks on eligibility_result.checks and policy.sources that
-- PostgreSQL enforces are left to the engine here (local development only).
-- Requires SQLite 3.38+ and PRAGMA foreign_keys = ON on every connection.
-- Created by the app's `python db/init_db.py` (eligibility_schema.ensure_schema). Base data once:
-- `python db/init_db.py --seed-eligibility`, or sqlite3 -bail <db> < "eligibility seed data.sql".
-- `init_db.py --fresh` deletes the local file: load the base data again afterwards.
-- Tests: python test_eligibility_schema.py
-- ════════════════════════════════════════════════════════════════════════════

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS policy (
  policy_code   TEXT PRIMARY KEY,
  policy_name   TEXT NOT NULL,
  region        TEXT NOT NULL CHECK (region IN ('US','EU')),
  version_label TEXT NOT NULL,
  sources       TEXT NOT NULL CHECK (json_valid(sources) AND json_type(sources) = 'array' AND json_array_length(sources) > 0)
);

CREATE TABLE IF NOT EXISTS policy_rule (
  rule_id     TEXT    PRIMARY KEY CHECK (rule_id GLOB '[A-Z]*-[A-Z]*-[0-9][0-9]'),
  policy_code TEXT    NOT NULL REFERENCES policy (policy_code),
  step        INTEGER NOT NULL CHECK (step > 0),
  rule_name   TEXT    NOT NULL,
  rule_kind   TEXT    NOT NULL CHECK (rule_kind IN ('check','information','trigger','window','calculation')),   -- U1-01
  pass_text   TEXT    NOT NULL,
  fail_text   TEXT,
  params      TEXT    NOT NULL DEFAULT '{}' CHECK (json_valid(params) AND json_type(params) = 'object'),
  version     INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  UNIQUE (policy_code, step),
  CHECK (rule_kind IN ('information','window','calculation') OR fail_text IS NOT NULL)   -- U1-01
);

-- Any UPDATE that changes a rule's content raises its version (unless the script sets version itself).
CREATE TRIGGER IF NOT EXISTS policy_rule_version
AFTER UPDATE OF policy_code, step, rule_name, rule_kind, pass_text, fail_text, params ON policy_rule
WHEN (NEW.policy_code, NEW.step, NEW.rule_name, NEW.rule_kind, NEW.pass_text, NEW.fail_text, NEW.params)
     IS NOT (OLD.policy_code, OLD.step, OLD.rule_name, OLD.rule_kind, OLD.pass_text, OLD.fail_text, OLD.params)
     AND NEW.version = OLD.version
BEGIN
  UPDATE policy_rule SET version = OLD.version + 1 WHERE rule_id = NEW.rule_id;
END;

CREATE TABLE IF NOT EXISTS eligibility_result (
  asset_id       INTEGER NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  scenario_id    INTEGER,           -- NULL = the asset's real inputs; else a saved scenario (R21)
  policy_code    TEXT    NOT NULL REFERENCES policy (policy_code),
  status         TEXT    NOT NULL CHECK (status IN ('in_scope','not_in_scope')),
  tier           TEXT    CHECK (tier IN ('partial','full')),
  in_scope_since INTEGER,
  reason_tag     TEXT,
  checks         TEXT    NOT NULL CHECK (json_valid(checks) AND json_type(checks) = 'array' AND json_array_length(checks) > 0),
  computed       TEXT    NOT NULL DEFAULT '{}' CHECK (json_valid(computed) AND json_type(computed) = 'object'),
  evaluated_at   TEXT    NOT NULL,   -- when the engine READ the inputs (run start), ISO-8601 UTC like the app
  CHECK ((status = 'in_scope') = (in_scope_since IS NOT NULL)),
  CHECK (tier IS NULL OR (policy_code = 'EU-GPL' AND status = 'in_scope'))
);
CREATE UNIQUE INDEX IF NOT EXISTS eligibility_result_key ON eligibility_result (asset_id, COALESCE(scenario_id, 0), policy_code);

-- Assets whose saved eligibility result is out of date → "re-assessment needed" (C-11). Same rules as PostgreSQL:
-- rule changed · rule removed · rule added · inputs changed (only the 20 eligibility inputs, R18) · asset changed.
-- One row per asset, scenario (NULL = real inputs) and reason; saved scenarios are flagged the same way (R21). Timestamps compare as ISO-8601 UTC text,
-- the app's format (e.g. 2026-11-11T09:30:00+00:00). The engine sets evaluated_at to the moment it read the inputs.
DROP VIEW IF EXISTS eligibility_outdated;
CREATE VIEW eligibility_outdated AS
SELECT DISTINCT asset_id, scenario_id, reason FROM (
  SELECT r.asset_id, r.scenario_id, CASE WHEN p.rule_id IS NULL THEN 'rule removed' ELSE 'rule changed' END AS reason
  FROM eligibility_result r, json_each(r.checks) c
  LEFT JOIN policy_rule p ON p.rule_id = json_extract(c.value, '$.rule_id')
  WHERE p.rule_id IS NULL OR json_extract(c.value, '$.rule_version') < p.version
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'rule added'
  FROM eligibility_result r
  JOIN policy_rule p ON p.policy_code = r.policy_code AND p.rule_kind <> 'calculation'                 -- U1-01
  WHERE NOT EXISTS (SELECT 1 FROM json_each(r.checks) c WHERE json_extract(c.value, '$.rule_id') = p.rule_id)
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'inputs changed'
  FROM eligibility_result r
  JOIN input_value v ON v.asset_id = r.asset_id AND v.updated_at > r.evaluated_at
  JOIN input i ON i.input_id = v.input_id AND i.id IN (
      'launch_markets', 'payer_mix_medicare', 'mode_of_administration_medicare_coverage', 'fda_orphan_drug_designation',
      'expected_usa_yoy_revenue_year_1_15', 'size_of_usa_yoy_addressable_population_year_1_15', 'expected_usa_yoy_market_share_year_1_15', 'average_treatment_duration',
      'expected_yoy_wac_pricing_opportunity_year_1_15', 'us_launch_timing', 'us_fda_approval_timing', 'usa_patent_expiry_date',
      'usa_end_of_regulatory_exclusivity_period', 'therapeutic_modality', 'therapeutic_class', 'indicated_in_the_treatment_of_cancer',
      'eu_maa_submission_timing', 'ema_orphan_designation', 'eu_ema_approval_timing', 'eu_launch_timing')
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'asset changed'
  FROM eligibility_result r
  JOIN asset a ON a.asset_id = r.asset_id AND a.updated_at > r.evaluated_at
);
