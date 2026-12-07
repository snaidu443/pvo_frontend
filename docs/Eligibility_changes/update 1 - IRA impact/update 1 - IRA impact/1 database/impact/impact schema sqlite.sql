-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Update 1 · impact results + past assessments · table definitions · SQLite (local development only)  3 Dec 2026
-- Same tables and columns as "impact schema postgres.sql". Safe to run on every start.
-- Needs the eligibility tables (created first), PRAGMA foreign_keys = ON, and the app
-- tables asset (asset_id), document (document_id). SQLite cannot check inside JSON lists; the engine does.
-- Tests: python test_impact_schema.py
-- ════════════════════════════════════════════════════════════════════════════

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS impact_result (
  asset_id             INTEGER NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  scenario_id          INTEGER,
  policy_code          TEXT    NOT NULL REFERENCES policy (policy_code),
  status               TEXT    NOT NULL CHECK (status IN ('calculated','not_in_scope')),
  lifetime_at_risk_usd REAL    CHECK (lifetime_at_risk_usd >= 0),
  lifetime_pct         REAL    CHECK (lifetime_pct BETWEEN 0 AND 1),
  summary              TEXT    NOT NULL DEFAULT '{}' CHECK (json_valid(summary) AND json_type(summary) = 'object'),
  by_year              TEXT    NOT NULL DEFAULT '[]' CHECK (json_valid(by_year) AND json_type(by_year) = 'array'),
  rule_versions        TEXT    NOT NULL CHECK (json_valid(rule_versions) AND json_type(rule_versions) = 'object' AND rule_versions <> '{}'),
  evaluated_at         TEXT    NOT NULL,   -- ISO-8601 UTC, = eligibility_result.evaluated_at of the same run
  CHECK ((status = 'calculated') = (lifetime_at_risk_usd IS NOT NULL AND lifetime_pct IS NOT NULL)),
  CHECK (status <> 'calculated' OR json_array_length(by_year) = 15)
);
CREATE UNIQUE INDEX IF NOT EXISTS impact_result_key ON impact_result (asset_id, COALESCE(scenario_id, 0), policy_code);

DROP VIEW IF EXISTS impact_outdated;
CREATE VIEW impact_outdated AS
SELECT DISTINCT asset_id, scenario_id, policy_code, reason FROM (
  SELECT i.asset_id, i.scenario_id, i.policy_code, o.reason
  FROM impact_result i
  JOIN eligibility_outdated o ON o.asset_id = i.asset_id AND o.scenario_id IS i.scenario_id
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, CASE WHEN p.rule_id IS NULL THEN 'rule removed' ELSE 'rule changed' END
  FROM impact_result i, json_each(i.rule_versions) v
  LEFT JOIN policy_rule p ON p.rule_id = v.key
  WHERE p.rule_id IS NULL OR v.value < p.version
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, 'rule added'
  FROM impact_result i
  JOIN policy_rule p ON p.policy_code = i.policy_code AND p.rule_kind = 'calculation'
  WHERE NOT EXISTS (SELECT 1 FROM json_each(i.rule_versions) v WHERE v.key = p.rule_id)
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, 'eligibility re-run'
  FROM impact_result i
  LEFT JOIN eligibility_result e ON e.asset_id = i.asset_id AND e.scenario_id IS i.scenario_id AND e.policy_code = i.policy_code
  WHERE e.evaluated_at IS NOT i.evaluated_at
);

CREATE TABLE IF NOT EXISTS assessment (
  assessment_id INTEGER PRIMARY KEY,
  asset_id      INTEGER NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  label         TEXT    NOT NULL CHECK (label IN ('assessed','data_only')),
  assessed_at   TEXT,
  kept_at       TEXT    NOT NULL,
  kept_by       TEXT    NOT NULL,   -- app user id (not a name or email)
  snapshot      TEXT    NOT NULL CHECK (json_valid(snapshot) AND json_type(snapshot) = 'object'
                                      AND json_type(snapshot, '$.inputs') IS 'array' AND json_type(snapshot, '$.documents') IS 'array'
                                      AND json_type(snapshot, '$.eligibility') IS 'array' AND json_type(snapshot, '$.impact') IS 'array'
                                      AND json_type(snapshot, '$.rules') IS 'array'),
  CHECK ((label = 'assessed') = (assessed_at IS NOT NULL)),
  CHECK (label = 'data_only' OR json_array_length(snapshot, '$.eligibility') > 0)
);
CREATE INDEX IF NOT EXISTS assessment_by_asset ON assessment (asset_id, kept_at DESC);

CREATE TABLE IF NOT EXISTS assessment_document (
  assessment_id INTEGER NOT NULL REFERENCES assessment (assessment_id) ON DELETE CASCADE,
  document_id   INTEGER NOT NULL REFERENCES document (document_id) ON DELETE CASCADE,   -- refused by the trigger below unless the asset is gone
  PRIMARY KEY (assessment_id, document_id)
);

CREATE TRIGGER IF NOT EXISTS assessment_no_update
BEFORE UPDATE ON assessment
BEGIN
  SELECT RAISE(ABORT, 'past assessments are read-only (UPDATE on assessment)');
END;
CREATE TRIGGER IF NOT EXISTS assessment_no_delete
BEFORE DELETE ON assessment
WHEN EXISTS (SELECT 1 FROM asset WHERE asset_id = OLD.asset_id)
BEGIN
  SELECT RAISE(ABORT, 'past assessments are read-only (DELETE on assessment)');
END;
CREATE TRIGGER IF NOT EXISTS assessment_document_no_update
BEFORE UPDATE ON assessment_document
BEGIN
  SELECT RAISE(ABORT, 'past assessments are read-only (UPDATE on assessment_document)');
END;
CREATE TRIGGER IF NOT EXISTS assessment_document_no_delete
BEFORE DELETE ON assessment_document
WHEN EXISTS (SELECT 1 FROM assessment a JOIN asset s ON s.asset_id = a.asset_id WHERE a.assessment_id = OLD.assessment_id)
BEGIN
  SELECT RAISE(ABORT, 'past assessments are read-only (DELETE on assessment_document; a document a past assessment used cannot be deleted)');
END;
