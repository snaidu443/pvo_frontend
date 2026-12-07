-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Eligibility page · table definitions · PostgreSQL (production)      23 Nov 2026 · Update 1 (3 Dec 2026)
-- UPDATE 1 replaces the file of the same name in the app's eligibility/ folder. Two changes, marked "U1-01":
--   policy_rule.rule_kind also allows 'calculation' (impact settings, no fail text), and eligibility_outdated's
--   'rule added' ignores calculation rules (they are never in eligibility checks). This file runs on every start,
--   so the old copy would put the old view back: replace it. Existing databases: "impact/001 ira rules postgres.sql".
-- Local development uses the SQLite twin: "eligibility schema sqlite.sql" (same tables and columns).
-- 1. Created by the app's `python db/init_db.py` through eligibility_schema.ensure_schema() (safe on every start;
--    see "init_db.py eligibility.patch"). Running this file by hand also works.
-- 2. Load the base data ONCE: `python db/init_db.py --seed-eligibility` (only when `policy` is empty), or run
--    "eligibility seed data.sql" by hand (a second run fails and changes nothing).
-- 3. Later rule changes: small UPDATE scripts; the trigger below raises the rule's version.
-- Existing app tables referenced: asset (asset_id, updated_at), input_value (asset_id, input_id, updated_at), input (input_id, id).
-- The app keeps *_at as ISO-8601 text (its convention); the view casts them to timestamptz, which also works if they
-- become real timestamps. asset_id is bigint here; it works as a foreign key whether the app's asset_id is integer or
-- bigint (E5). scenario_id will reference the app's saved-scenario table once it exists (R21).
-- Tests: test_eligibility_postgres.sql. Design and decisions: "eligibility rules analysis.md".
-- ════════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS policy (                 -- one row per policy (4)
  policy_code   text    PRIMARY KEY,                -- IRA, MFN, JCA, EU-GPL
  policy_name   text    NOT NULL,
  region        text    NOT NULL CHECK (region IN ('US','EU')),   -- Launch Markets switch-off: US only → EU policies off, EU only → US policies off
  version_label text    NOT NULL,                   -- placeholder shown on the page (E-25)
  sources       jsonb   NOT NULL,                   -- [{"title","url"}]: source links shown with each check
  CHECK (jsonb_typeof(sources) = 'array' AND jsonb_array_length(sources) > 0),
  CHECK (NOT jsonb_path_exists(sources, '$[*] ? (!exists(@.title) || !(@.url like_regex "^https://"))'))
);

CREATE TABLE IF NOT EXISTS policy_rule (            -- one row per check (20 at base, 22 after Update 1); the rule_id is shown on the page
  rule_id     text     PRIMARY KEY CHECK (rule_id ~ '^[A-Z]+-[A-Z]+-[0-9]{2}$'),   -- e.g. IRA-ELIG-01
  policy_code text     NOT NULL REFERENCES policy,
  step        smallint NOT NULL CHECK (step > 0),
  rule_name   text     NOT NULL,
  rule_kind   text     NOT NULL CONSTRAINT policy_rule_rule_kind_check
                       CHECK (rule_kind IN ('check','information','trigger','window','calculation')),   -- U1-01
  pass_text   text     NOT NULL,                    -- on-screen text; {placeholders} filled by the engine
  fail_text   text,                                 -- NULL only for information / window steps and calculation rules
  params      jsonb    NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(params) = 'object'),
  version     integer  NOT NULL DEFAULT 1 CHECK (version > 0),   -- raised by the trigger below when the rule changes
  UNIQUE (policy_code, step),
  CONSTRAINT policy_rule_fail_text_check CHECK (rule_kind IN ('information','window','calculation') OR fail_text IS NOT NULL)   -- U1-01
);

-- Any UPDATE that changes a rule's content raises its version (unless the script sets version itself),
-- so results run on the old rule appear in eligibility_outdated.
CREATE OR REPLACE FUNCTION policy_rule_bump_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (NEW.policy_code, NEW.step, NEW.rule_name, NEW.rule_kind, NEW.pass_text, NEW.fail_text, NEW.params)
     IS DISTINCT FROM (OLD.policy_code, OLD.step, OLD.rule_name, OLD.rule_kind, OLD.pass_text, OLD.fail_text, OLD.params)
     AND NEW.version = OLD.version THEN
    NEW.version := OLD.version + 1;
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER policy_rule_version BEFORE UPDATE ON policy_rule
  FOR EACH ROW EXECUTE FUNCTION policy_rule_bump_version();

-- checks: one item per rule (per indication for JCA), in step order:
--   {"rule_id","rule_version","indication_id" (JCA only),"state": pass | not_met | not_evaluated,
--    "display_text" (only when evaluated),"inputs_used": [{"input_id","indication_id","value","source","status"}]}
-- computed: dates, yearly Medicare spend vs threshold, MFN model, launch category;
--   JCA "indications": [{"indication_id","status","in_scope_since"}].
CREATE TABLE IF NOT EXISTS eligibility_result (     -- one row per asset × scenario × policy; a run replaces its 4 rows
  asset_id       bigint      NOT NULL REFERENCES asset (asset_id) ON DELETE CASCADE,
  scenario_id    bigint,                              -- NULL = the asset's real inputs; else a saved scenario (R21)
  policy_code    text        NOT NULL REFERENCES policy,
  status         text        NOT NULL CHECK (status IN ('in_scope','not_in_scope')),
  tier           text        CHECK (tier IN ('partial','full')),        -- EU-GPL only
  in_scope_since smallint,
  reason_tag     text,                                                    -- e.g. 'US-only launch'
  checks         jsonb       NOT NULL,
  computed       jsonb       NOT NULL DEFAULT '{}',
  evaluated_at   timestamptz NOT NULL,                -- when the engine READ the inputs (run start)
  UNIQUE NULLS NOT DISTINCT (asset_id, scenario_id, policy_code),
  CHECK ((status = 'in_scope') = (in_scope_since IS NOT NULL)),
  CHECK (tier IS NULL OR (policy_code = 'EU-GPL' AND status = 'in_scope')),
  CHECK (jsonb_typeof(computed) = 'object'),
  CHECK (jsonb_typeof(checks) = 'array' AND jsonb_array_length(checks) > 0),
  CHECK (NOT jsonb_path_exists(checks,
    '$[*] ? (!exists(@.rule_id) || !exists(@.rule_version)
             || !(@.state == "pass" || @.state == "not_met" || @.state == "not_evaluated")
             || (@.state == "not_evaluated" && exists(@.display_text))
             || (@.state != "not_evaluated" && !exists(@.display_text)))'))
);

-- Assets whose saved eligibility result is out of date → "re-assessment needed" (C-11: inputs or policies changed).
-- Computed on every query (nothing stored). One row per asset and reason:
--   rule changed   · a saved check used an older version of its rule
--   rule removed   · a saved check refers to a rule that no longer exists
--   rule added     · the policy has a rule that is not in the saved checks (calculation rules excepted, U1-01)
--   inputs changed · one of the 20 inputs eligibility reads was written after the run (R18)
--   asset changed  · the asset row changed after the run (the app also stamps it when indications change or values are cleared)
-- One row per asset, scenario (NULL = real inputs) and reason. Saved scenarios are flagged by the same rules (R21).
-- Needs the app tables asset (asset_id, updated_at), input_value (asset_id, input_id, updated_at) and input (input_id, id).
-- The engine sets evaluated_at to the moment it READ the inputs (run start), not the save time.
CREATE OR REPLACE VIEW eligibility_outdated AS
SELECT DISTINCT asset_id, scenario_id, reason FROM (
  SELECT r.asset_id, r.scenario_id, CASE WHEN p.rule_id IS NULL THEN 'rule removed' ELSE 'rule changed' END AS reason
  FROM eligibility_result r
  CROSS JOIN LATERAL jsonb_array_elements(r.checks) AS c
  LEFT JOIN policy_rule p ON p.rule_id = c->>'rule_id'
  WHERE p.rule_id IS NULL OR (c->>'rule_version')::int < p.version
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'rule added'
  FROM eligibility_result r
  JOIN policy_rule p ON p.policy_code = r.policy_code AND p.rule_kind <> 'calculation'                 -- U1-01
  WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r.checks) AS c WHERE c->>'rule_id' = p.rule_id)
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'inputs changed'
  FROM eligibility_result r
  JOIN input_value v ON v.asset_id = r.asset_id AND v.updated_at::timestamptz > r.evaluated_at   -- app stores ISO text (E3)
  JOIN input i ON i.input_id = v.input_id AND i.id IN (
      'launch_markets', 'payer_mix_medicare', 'mode_of_administration_medicare_coverage', 'fda_orphan_drug_designation',
      'expected_usa_yoy_revenue_year_1_15', 'size_of_usa_yoy_addressable_population_year_1_15', 'expected_usa_yoy_market_share_year_1_15', 'average_treatment_duration',
      'expected_yoy_wac_pricing_opportunity_year_1_15', 'us_launch_timing', 'us_fda_approval_timing', 'usa_patent_expiry_date',
      'usa_end_of_regulatory_exclusivity_period', 'therapeutic_modality', 'therapeutic_class', 'indicated_in_the_treatment_of_cancer',
      'eu_maa_submission_timing', 'ema_orphan_designation', 'eu_ema_approval_timing', 'eu_launch_timing')
  UNION ALL
  SELECT r.asset_id, r.scenario_id, 'asset changed'
  FROM eligibility_result r
  JOIN asset a ON a.asset_id = r.asset_id AND a.updated_at::timestamptz > r.evaluated_at        -- app stores ISO text (E3)
) AS x;
