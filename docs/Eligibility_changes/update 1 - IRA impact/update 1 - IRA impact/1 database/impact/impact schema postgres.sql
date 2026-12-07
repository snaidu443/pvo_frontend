-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Update 1 · impact results + past assessments · table definitions · PostgreSQL (production)   3 Dec 2026
-- Safe to run on every start (IF NOT EXISTS / OR REPLACE), like "eligibility schema postgres.sql".
-- Needs: the eligibility tables (created first) and the app tables
--        asset (asset_id), document (document_id).
-- Changes U1-06 (results) and U1-07 (past assessments) in CHANGELOG.md; spec in "3 impact engine/IMPACT_ENGINE.md". SQLite twin: "impact schema sqlite.sql".
-- Tested 3 Dec on PostgreSQL 16 with test_impact_postgres.sql. Re-run it on the Lakebase dev database before release.
-- ════════════════════════════════════════════════════════════════════════════

-- by_year (calculated): 15 items in calendar order (Year 1 = the asset's first US launch year):
--   {"year", "us_revenue", "medicare_spend", "threshold", "at_risk", "revenue_after_mfp",
--    "indications": [{"indication_id", "us_revenue", "medicare_spend", "at_risk"}]}
-- summary: JSON object; its keys (always / only when calculated) are listed in IMPACT_ENGINE.md §4.
-- rule_versions: {"IRA-ELIG-01": 1, …, "IRA-IMP-01": 1} – EVERY policy_rule row of the policy (all kinds) at run time,
--   also when not in scope and the run stopped early (IMPACT_ENGINE.md §4).
CREATE TABLE IF NOT EXISTS impact_result (           -- one row per asset × scenario × policy; written in the same transaction as eligibility
  asset_id             bigint        NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  scenario_id          bigint,                          -- NULL = the asset's real inputs (as eligibility_result)
  policy_code          text          NOT NULL REFERENCES policy,
  status               text          NOT NULL CHECK (status IN ('calculated','not_in_scope')),
  lifetime_at_risk_usd numeric(16,2) CHECK (lifetime_at_risk_usd >= 0),
  lifetime_pct         numeric(9,6)  CHECK (lifetime_pct BETWEEN 0 AND 1),     -- of 15-year US revenue
  summary              jsonb         NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(summary) = 'object'),
  by_year              jsonb         NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(by_year) = 'array'),
  rule_versions        jsonb         NOT NULL CHECK (jsonb_typeof(rule_versions) = 'object' AND rule_versions <> '{}'),
  evaluated_at         timestamptz   NOT NULL,           -- = eligibility_result.evaluated_at of the same run
  UNIQUE NULLS NOT DISTINCT (asset_id, scenario_id, policy_code),
  CHECK ((status = 'calculated') = (lifetime_at_risk_usd IS NOT NULL AND lifetime_pct IS NOT NULL)),
  CHECK (status <> 'calculated' OR jsonb_array_length(by_year) = 15)
);

-- Impact results that are out of date → "Re-calculation needed". One row per result and reason:
--   any eligibility_outdated reason for the asset/scenario · rule changed / rule removed (a rule in rule_versions)
--   · rule added (a calculation rule of the policy the run did not use) · eligibility re-run (times differ or row gone)
CREATE OR REPLACE VIEW impact_outdated AS
SELECT DISTINCT asset_id, scenario_id, policy_code, reason FROM (
  SELECT i.asset_id, i.scenario_id, i.policy_code, o.reason
  FROM impact_result i
  JOIN eligibility_outdated o ON o.asset_id = i.asset_id AND o.scenario_id IS NOT DISTINCT FROM i.scenario_id
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, CASE WHEN p.rule_id IS NULL THEN 'rule removed' ELSE 'rule changed' END
  FROM impact_result i
  CROSS JOIN LATERAL jsonb_each_text(i.rule_versions) AS v
  LEFT JOIN policy_rule p ON p.rule_id = v.key
  WHERE p.rule_id IS NULL OR v.value::int < p.version
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, 'rule added'
  FROM impact_result i
  JOIN policy_rule p ON p.policy_code = i.policy_code AND p.rule_kind = 'calculation'
  WHERE NOT (i.rule_versions ? p.rule_id)
  UNION ALL
  SELECT i.asset_id, i.scenario_id, i.policy_code, 'eligibility re-run'
  FROM impact_result i
  LEFT JOIN eligibility_result e ON e.asset_id = i.asset_id AND e.scenario_id IS NOT DISTINCT FROM i.scenario_id
                                AND e.policy_code = i.policy_code
  WHERE e.evaluated_at IS DISTINCT FROM i.evaluated_at
) AS x;

-- Past assessments (U1-07). Start New Assessment writes one row (never for an empty asset), then clears inputs
-- (except the asset name) and results. Read-only: UPDATE is refused; DELETE only happens with the asset.
-- snapshot: JSON object; the database requires the list keys inputs, documents, eligibility, impact, rules.
--   Full layout (schema_version 1, with asset, indications, policies): "2 eligibility changes.md" U1-13.
-- Viewing: same access check as the asset (user_asset / admin); the app reads it, never writes it again.
CREATE TABLE IF NOT EXISTS assessment (
  assessment_id bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  asset_id      bigint      NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  label         text        NOT NULL CHECK (label IN ('assessed','data_only')),   -- "Assessed" / "Data only – not assessed"
  assessed_at   timestamptz,                         -- evaluated_at of the kept results; NULL for data only
  kept_at       timestamptz NOT NULL DEFAULT now(),
  kept_by       text        NOT NULL,                -- app user id of who pressed Start New Assessment (an id, not a name or email)
  snapshot      jsonb       NOT NULL,
  CHECK ((label = 'assessed') = (assessed_at IS NOT NULL)),
  CHECK (jsonb_typeof(snapshot) = 'object' AND snapshot ?& array['inputs','documents','eligibility','impact','rules']),
  CHECK (jsonb_typeof(snapshot->'inputs') = 'array' AND jsonb_typeof(snapshot->'eligibility') = 'array'),
  CHECK (label = 'data_only' OR jsonb_array_length(snapshot->'eligibility') > 0)
);
CREATE INDEX IF NOT EXISTS assessment_by_asset ON assessment (asset_id, kept_at DESC);

-- Documents a kept assessment used cannot be deleted. The link cascades from the document, and its trigger refuses
-- that delete while the asset still exists; deleting the asset (which removes documents and assessments) works.
CREATE TABLE IF NOT EXISTS assessment_document (
  assessment_id bigint NOT NULL REFERENCES assessment ON DELETE CASCADE,
  document_id   bigint NOT NULL REFERENCES document (document_id) ON DELETE CASCADE,
  PRIMARY KEY (assessment_id, document_id)
);

-- Read-only: UPDATE always refused; DELETE only once the asset row is gone (i.e. during the asset's cascade).
CREATE OR REPLACE FUNCTION assessment_read_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM asset WHERE asset_id = OLD.asset_id) THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'past assessments are read-only (% on assessment)', TG_OP;
END $$;
CREATE OR REPLACE FUNCTION assessment_document_read_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM assessment a JOIN asset s ON s.asset_id = a.asset_id
                                      WHERE a.assessment_id = OLD.assessment_id) THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'past assessments are read-only (% on assessment_document; a document a past assessment used cannot be deleted)', TG_OP;
END $$;
CREATE OR REPLACE TRIGGER assessment_read_only BEFORE UPDATE OR DELETE ON assessment
  FOR EACH ROW EXECUTE FUNCTION assessment_read_only();
CREATE OR REPLACE TRIGGER assessment_document_read_only BEFORE UPDATE OR DELETE ON assessment_document
  FOR EACH ROW EXECUTE FUNCTION assessment_document_read_only();
