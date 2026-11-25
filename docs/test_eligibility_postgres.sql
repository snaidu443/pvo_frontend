-- Tests for the eligibility tables and base data on PostgreSQL (production). Runs in one transaction, rolled back.
-- Needs the app tables asset (asset_id, updated_at), input (input_id, id) and input_value (asset_id, input_id, updated_at), then
-- "eligibility schema postgres.sql" and "eligibility seed data.sql":
--   psql -v ON_ERROR_STOP=1 -f test_eligibility_postgres.sql      (every line must start with "ok")
\set QUIET on
\pset tuples_only on
\pset format unaligned
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(label text, stmt text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE stmt;
  EXCEPTION WHEN others THEN RETURN 'ok    rejected: ' || label || '  [' || SQLSTATE || ' ' || left(SQLERRM, 70) || ']';
  END;
  RETURN 'FAIL  accepted: ' || label;
END $$;
CREATE FUNCTION pg_temp.reasons(a bigint) RETURNS text LANGUAGE sql AS
  $$ SELECT coalesce(string_agg(reason, ',' ORDER BY reason), '') FROM eligibility_outdated WHERE asset_id = a AND scenario_id IS NULL $$;
CREATE FUNCTION pg_temp.scen(a bigint, sc bigint) RETURNS text LANGUAGE sql AS
  $$ SELECT coalesce(string_agg(reason, ',' ORDER BY reason), '') FROM eligibility_outdated WHERE asset_id = a AND scenario_id = sc $$;
CREATE FUNCTION pg_temp.ok(cond boolean, label text) RETURNS text LANGUAGE sql AS
  $$ SELECT CASE WHEN cond THEN 'ok    ' ELSE 'FAIL  ' END || label $$;

SELECT '--- base data';
SELECT pg_temp.ok((SELECT count(*) FROM policy) = 4 AND (SELECT sum(jsonb_array_length(sources)) FROM policy) = 17
             AND (SELECT count(*) FROM policy_rule) = 20 AND (SELECT max(version) FROM policy_rule) = 1
             AND (SELECT count(*) FROM policy_rule, jsonb_object_keys(params)) = 41,
             '4 policies, 17 source links, 20 rules, 41 parameter keys, all version 1');
SELECT pg_temp.ok((SELECT count(*) FROM policy_rule WHERE rule_id IN ('IRA-ELIG-02','MFN-ELIG-03') AND rule_kind = 'check'
                  AND fail_text = 'Excluded: inpatient (Medicare Part A)' AND params->'part_a_options' = '["Inpatient (Medicare Part A)"]') = 2,
             'inpatient (Medicare Part A) is Not met for IRA and MFN');

SELECT '--- version trigger';
UPDATE policy_rule SET params = jsonb_set(params, '{threshold_growth_rate}', '0.03') WHERE rule_id = 'IRA-ELIG-04';
UPDATE policy_rule SET pass_text = pass_text WHERE rule_id = 'IRA-ELIG-01';
SELECT pg_temp.ok((SELECT string_agg(rule_id || '=' || version, ',') FROM policy_rule WHERE version > 1) = 'IRA-ELIG-04=2',
             'a changed parameter raises only that rule''s version; a no-op update does not');
UPDATE policy_rule SET params = jsonb_set(params, '{threshold_growth_rate}', '0.0263'), version = 1 WHERE rule_id = 'IRA-ELIG-04';
SELECT pg_temp.ok((SELECT version FROM policy_rule WHERE rule_id = 'IRA-ELIG-04') = 1, 'a script that sets version itself is not overridden');

SELECT '--- constraints (each must be rejected)';
SELECT pg_temp.expect_fail('params not a JSON object',      $q$UPDATE policy_rule SET params = '[1]' WHERE rule_id = 'IRA-ELIG-01'$q$);
SELECT pg_temp.expect_fail('source link not https',         $q$UPDATE policy SET sources = '[{"title":"t","url":"http://x"}]' WHERE policy_code = 'IRA'$q$);
SELECT pg_temp.expect_fail('source without a title',        $q$UPDATE policy SET sources = '[{"url":"https://x"}]' WHERE policy_code = 'IRA'$q$);
SELECT pg_temp.expect_fail('bad rule_id format',            $q$INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text,fail_text) VALUES ('IRA-1','IRA',9,'n','check','p','f')$q$);
SELECT pg_temp.expect_fail('check rule without fail_text',  $q$INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text) VALUES ('IRA-ELIG-09','IRA',9,'n','check','p')$q$);
SELECT pg_temp.expect_fail('two rules on the same step',    $q$INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text,fail_text) VALUES ('IRA-ELIG-09','IRA',1,'n','check','p','f')$q$);
SELECT pg_temp.expect_fail('rule for unknown policy',       $q$INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text,fail_text) VALUES ('XYZ-ELIG-01','XYZ',1,'n','check','p','f')$q$);
INSERT INTO asset (asset_id, updated_at) VALUES (900001, '2026-11-25 09:00+00');
INSERT INTO input (input_id, id) VALUES (900007, 'payer_mix_medicare'), (900008, 'competitor_phase_of_development');
INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (900001, 900007, '2026-11-25 09:00+00');
SELECT pg_temp.expect_fail('result for unknown asset',      $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (999999,'IRA','not_in_scope','[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"not_met","display_text":"x"}]',now())$q$);
SELECT pg_temp.expect_fail('result without evaluated_at',   $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks) VALUES (900001,'MFN','not_in_scope','[{"rule_id":"MFN-ELIG-01","rule_version":1,"state":"not_met","display_text":"x"}]')$q$);
SELECT pg_temp.expect_fail('in scope without since year',   $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'IRA','in_scope','[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"pass","display_text":"Yes"}]',now())$q$);
SELECT pg_temp.expect_fail('tier on a non-EU-GPL policy',   $q$INSERT INTO eligibility_result (asset_id,policy_code,status,in_scope_since,tier,checks,evaluated_at) VALUES (900001,'IRA','in_scope',2041,'full','[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"pass","display_text":"Yes"}]',now())$q$);
SELECT pg_temp.expect_fail('empty checks list',             $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'MFN','not_in_scope','[]',now())$q$);
SELECT pg_temp.expect_fail('check without rule_id',         $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'MFN','not_in_scope','[{"rule_version":1,"state":"not_met","display_text":"x"}]',now())$q$);
SELECT pg_temp.expect_fail('check with unknown state',      $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'MFN','not_in_scope','[{"rule_id":"MFN-ELIG-01","rule_version":1,"state":"pending","display_text":"x"}]',now())$q$);
SELECT pg_temp.expect_fail('not_evaluated with text',       $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'MFN','not_in_scope','[{"rule_id":"MFN-ELIG-02","rule_version":1,"state":"not_evaluated","display_text":"x"}]',now())$q$);
SELECT pg_temp.expect_fail('evaluated check without text',  $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'MFN','not_in_scope','[{"rule_id":"MFN-ELIG-01","rule_version":1,"state":"not_met"}]',now())$q$);

SELECT '--- realistic run: a complete set of checks for every policy (synthetic ids)';
INSERT INTO eligibility_result (asset_id, policy_code, status, in_scope_since, tier, checks, evaluated_at)
SELECT 900001, p.policy_code,
       CASE p.policy_code WHEN 'MFN' THEN 'not_in_scope' ELSE 'in_scope' END,
       CASE p.policy_code WHEN 'IRA' THEN 2041 WHEN 'JCA' THEN 2029 WHEN 'EU-GPL' THEN 2028 END,
       CASE p.policy_code WHEN 'EU-GPL' THEN 'partial' END,
       (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'rule_id', r.rule_id, 'rule_version', r.version, 'indication_id', i.ind,
                 'state', s.st,
                 'display_text', CASE s.st WHEN 'pass' THEN r.pass_text WHEN 'not_met' THEN coalesce(r.fail_text, 'Not met') END))
               ORDER BY i.ind NULLS FIRST, r.step)
        FROM policy_rule r
        CROSS JOIN (SELECT unnest(CASE WHEN p.policy_code = 'JCA' THEN ARRAY[11,12] ELSE ARRAY[NULL::int] END) AS ind) i
        CROSS JOIN LATERAL (SELECT CASE
             WHEN p.policy_code = 'IRA' THEN 'pass'
             WHEN p.policy_code = 'MFN' THEN CASE WHEN r.step < 3 THEN 'pass' WHEN r.step = 3 THEN 'not_met' ELSE 'not_evaluated' END
             WHEN p.policy_code = 'JCA' THEN CASE WHEN i.ind = 12 AND r.step = 1 THEN 'pass' ELSE 'not_met' END
             ELSE CASE WHEN r.step = 1 THEN 'pass' ELSE 'not_evaluated' END END AS st) s
        WHERE r.policy_code = p.policy_code),
       '2026-11-25 10:00+00'
FROM policy p;
SELECT pg_temp.expect_fail('second IRA row for the asset',  $q$INSERT INTO eligibility_result (asset_id,policy_code,status,checks,evaluated_at) VALUES (900001,'IRA','not_in_scope','[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"not_met","display_text":"x"}]',now())$q$);
INSERT INTO eligibility_result (asset_id, scenario_id, policy_code, status, in_scope_since, checks, evaluated_at)
SELECT 900001, 5, policy_code, status, 2042, checks, evaluated_at FROM eligibility_result WHERE asset_id = 900001 AND policy_code = 'IRA';
SELECT pg_temp.expect_fail('second IRA row for saved scenario 5', $q$INSERT INTO eligibility_result (asset_id,scenario_id,policy_code,status,checks,evaluated_at) VALUES (900001,5,'IRA','not_in_scope','[{"rule_id":"IRA-ELIG-01","rule_version":1,"state":"not_met","display_text":"x"}]',now())$q$);
SELECT pg_temp.ok((SELECT count(*) FROM eligibility_result WHERE asset_id = 900001 AND scenario_id IS NULL) = 4
             AND (SELECT sum(jsonb_array_length(checks)) FROM eligibility_result WHERE asset_id = 900001 AND scenario_id IS NULL) = 25,
             '4 result rows with 25 check items (IRA 6, MFN 7, JCA 5 × 2 indications, EU-GPL 2)');

SELECT '--- re-assessment flag (eligibility_outdated): each reason appears, then clears';
SELECT pg_temp.ok(pg_temp.reasons(900001) = '' AND pg_temp.scen(900001, 5) = '', 'nothing flagged right after the run (real result and saved scenario)');
UPDATE policy_rule SET fail_text = fail_text || '.' WHERE rule_id = 'IRA-ELIG-04';
SELECT pg_temp.ok(pg_temp.reasons(900001) = 'rule changed' AND pg_temp.scen(900001, 5) = 'rule changed', 'rule changed   → flagged (real and scenario)');
UPDATE policy_rule SET fail_text = rtrim(fail_text, '.'), version = 1 WHERE rule_id = 'IRA-ELIG-04';
CREATE TEMP TABLE saved_rule AS SELECT * FROM policy_rule WHERE rule_id = 'JCA-SCOPE-05';
DELETE FROM policy_rule WHERE rule_id = 'JCA-SCOPE-05';
SELECT pg_temp.ok(pg_temp.reasons(900001) = 'rule removed', 'rule removed   → flagged');
INSERT INTO policy_rule SELECT * FROM saved_rule;
INSERT INTO policy_rule (rule_id,policy_code,step,rule_name,rule_kind,pass_text,fail_text) VALUES ('IRA-ELIG-07','IRA',7,'New check','check','p','f');
SELECT pg_temp.ok(pg_temp.reasons(900001) = 'rule added', 'rule added     → flagged');
DELETE FROM policy_rule WHERE rule_id = 'IRA-ELIG-07';
INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (900001, 900008, '2026-11-25 11:00+00');
SELECT pg_temp.ok(pg_temp.reasons(900001) = '', 'a change to an input eligibility does not read is NOT flagged (R18)');
INSERT INTO input_value (asset_id, input_id, updated_at) VALUES (900001, 900007, '2026-11-25 11:00+00');
SELECT pg_temp.ok(pg_temp.reasons(900001) = 'inputs changed' AND pg_temp.scen(900001, 5) = 'inputs changed', 'inputs changed → flagged (real and scenario)');
DELETE FROM input_value WHERE asset_id = 900001 AND updated_at = '2026-11-25 11:00+00';
UPDATE asset SET updated_at = '2026-11-25 11:00+00' WHERE asset_id = 900001;
SELECT pg_temp.ok(pg_temp.reasons(900001) = 'asset changed', 'asset changed  → flagged');
UPDATE eligibility_result SET evaluated_at = '2026-11-25 12:00+00' WHERE asset_id = 900001 AND scenario_id IS NULL;
SELECT pg_temp.ok(pg_temp.reasons(900001) = '' AND pg_temp.scen(900001, 5) = 'asset changed', 're-running the real inputs clears their flag; the saved scenario stays flagged (R21)');
DELETE FROM input_value WHERE asset_id = 900001;
DELETE FROM asset WHERE asset_id = 900001;
SELECT pg_temp.ok((SELECT count(*) FROM eligibility_result WHERE asset_id = 900001) = 0, 'deleting the asset deletes its results');
ROLLBACK;
