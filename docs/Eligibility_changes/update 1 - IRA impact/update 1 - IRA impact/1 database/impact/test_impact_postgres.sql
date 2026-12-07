-- Update 1 database tests on PostgreSQL (production). Runs in one transaction and is ROLLED BACK: safe on a database
-- that already has assets. It uses its own rows (asset_id / document_id 900101+, asset names ZZ-TEST-U1-…) and every
-- check is limited to them, so other assets' rows never change a result.
-- Needs: the app tables asset, input, input_value, document; Update 1's "eligibility schema postgres.sql"; the base
-- data; `init_db.py --apply-update-1` (both 001 files); "impact schema postgres.sql". Run:
--   psql -v ON_ERROR_STOP=1 -f test_impact_postgres.sql      (every line must start with "ok")
-- If an INSERT in the SETUP block fails on a NOT NULL column of your asset or document table that is not listed
-- there, add that column with any valid value. Change nothing else.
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
CREATE FUNCTION pg_temp.ok(cond boolean, label text) RETURNS text LANGUAGE sql AS
  $$ SELECT CASE WHEN cond THEN 'ok    ' ELSE 'FAIL  ' END || label $$;
CREATE FUNCTION pg_temp.impact_reasons() RETURNS text LANGUAGE sql AS
  $$ SELECT coalesce(string_agg(reason, ',' ORDER BY reason), '') FROM impact_outdated WHERE asset_id BETWEEN 900101 AND 900199 $$;
CREATE FUNCTION pg_temp.elig_outdated() RETURNS bigint LANGUAGE sql AS
  $$ SELECT count(*) FROM eligibility_outdated WHERE asset_id BETWEEN 900101 AND 900199 $$;

SELECT '--- rule changes';
SELECT pg_temp.ok((SELECT string_agg(rule_id || '@' || step || 'v' || version, ',' ORDER BY step) FROM policy_rule WHERE policy_code = 'IRA')
  = 'IRA-ELIG-01@1v1,IRA-ELIG-02@2v2,IRA-ELIG-03@3v1,IRA-ELIG-07@4v1,IRA-ELIG-04@5v3,IRA-ELIG-05@6v2,IRA-ELIG-06@7v2,IRA-IMP-01@8v1',
  'IRA steps 1–8 (ELIG-07 at 4, IMP-01 at 8); changed rules raised a version');
SELECT pg_temp.ok((SELECT count(*) FROM policy_rule) = 22 AND (SELECT version FROM policy_rule WHERE rule_id = 'MFN-ELIG-03') = 2, '22 rules; MFN-ELIG-03 texts changed (v2)');
SELECT pg_temp.ok((SELECT params->'threshold_usd' FROM policy_rule WHERE rule_id = 'IRA-ELIG-04') = '{"2025": 206680891}'
             AND (SELECT params->'tiers'->0->>'ceiling' FROM policy_rule WHERE rule_id = 'IRA-IMP-01') = '0.40',
             'threshold keyed 2025; IRA-IMP-01 tiers');
SELECT pg_temp.ok((SELECT count(*) FROM policy_rule WHERE rule_id IN ('IRA-ELIG-02', 'MFN-ELIG-03')
                     AND params->'none_options' = '["None of the above"]'
                     AND params->>'none_fail_text' = 'Excluded: no Medicare Part B or Part D coverage'
                     AND NOT params ?| array['part_bd_options', 'part_bd_label']) = 2,
             'IRA-ELIG-02 and MFN-ELIG-03: "None of the above" → Not met with the same text; no "Both" parameters');
SELECT pg_temp.ok((SELECT params ?& array['zero_text_generic','zero_text_window','zero_text_no_spend'] FROM policy_rule WHERE rule_id = 'IRA-IMP-01'),
             'IRA-IMP-01 has the three $0 texts');
SELECT pg_temp.ok((SELECT count(*) FROM pg_constraint WHERE conrelid = 'policy_rule'::regclass AND contype = 'c'
                   AND pg_get_constraintdef(oid) LIKE '%rule_kind%') = 2, 'exactly two rule_kind checks (old ones dropped)');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM input_option o JOIN input n USING (input_id)
                              WHERE n.id = 'mode_of_administration_medicare_coverage'
                                AND o.value IN ('Inpatient (Medicare Part A)', 'Inpatient (Medicare Part B)',
                                                'Outpatient, HCP-administered (Medicare Part B)', 'Outpatient, patient-administered (Medicare Part D)')),
             'no old Mode of Administration option text left in the catalogue');
SELECT pg_temp.ok((SELECT count(*) FROM input_option o JOIN input n USING (input_id)
                   WHERE n.id = 'mode_of_administration_medicare_coverage' AND o.value = 'None of the above') = 1,
             'catalogue offers "None of the above" once');
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'document' AND column_name = 'replaced_at'),
             'document.replaced_at exists');
SELECT pg_temp.expect_fail('unknown rule_kind', $q$INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text) VALUES ('IRA-IMP-02','IRA',9,'x','formula','x','x')$q$);
SELECT pg_temp.expect_fail('check without fail text', $q$INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text) VALUES ('IRA-ELIG-08','IRA',9,'x','check','x')$q$);

-- ── SETUP: the test's own app rows (add a column here only if your table requires it) ──
INSERT INTO asset (asset_id, name, updated_at) VALUES
  (900101, 'ZZ-TEST-U1-1', '2026-12-03T10:00:00+00:00'),
  (900102, 'ZZ-TEST-U1-2', '2026-12-03T10:00:00+00:00'),
  (900103, 'ZZ-TEST-U1-3', '2026-12-03T10:00:00+00:00');
INSERT INTO document (document_id, asset_id, file_name, size_bytes, suffix, macro_enabled, uploaded_at) VALUES
  (900110, 900101, 'test cdp.pdf', 1, '.pdf', 0, '2026-12-03T10:00:00+00:00'),
  (900112, 900101, 'test ci.pdf',  1, '.pdf', 0, '2026-12-03T10:00:00+00:00');
-- ── end SETUP ──

SELECT '--- results and outdated views (assets 900101–900103 only)';
INSERT INTO eligibility_result (asset_id, policy_code, status, in_scope_since, checks, evaluated_at)
SELECT 900101, 'IRA', 'in_scope', 2036,
       jsonb_agg(jsonb_build_object('rule_id', rule_id, 'rule_version', version, 'state', 'pass', 'display_text', 'x') ORDER BY step),
       '2026-12-03T10:00:00+00:00'
FROM policy_rule WHERE policy_code = 'IRA' AND rule_kind <> 'calculation';
SELECT pg_temp.ok(pg_temp.elig_outdated() = 0, 'eligibility result with the 7 IRA checks is current (IRA-IMP-01 is not ''rule added'')');
INSERT INTO impact_result (asset_id, policy_code, status, lifetime_at_risk_usd, lifetime_pct, summary, by_year, rule_versions, evaluated_at)
SELECT 900101, 'IRA', 'calculated', 446955093.83, 0.060234, '{"tier": "Short-monopoly"}',
       (SELECT jsonb_agg(jsonb_build_object('year', y)) FROM generate_series(2028, 2042) y),
       jsonb_object_agg(rule_id, version), '2026-12-03T10:00:00+00:00'
FROM policy_rule WHERE policy_code = 'IRA';
SELECT pg_temp.ok(pg_temp.impact_reasons() = '', 'impact result of the same run is current');
INSERT INTO eligibility_result (asset_id, policy_code, status, checks, evaluated_at)
SELECT 900103, 'IRA', 'not_in_scope', checks, evaluated_at FROM eligibility_result WHERE asset_id = 900101 AND policy_code = 'IRA';
INSERT INTO impact_result (asset_id, policy_code, status, rule_versions, evaluated_at)
SELECT 900103, 'IRA', 'not_in_scope', rule_versions, evaluated_at FROM impact_result WHERE asset_id = 900101;
SELECT pg_temp.ok(pg_temp.impact_reasons() = '', 'a not-in-scope result listing every IRA rule (IRA-IMP-01 too) is current');
UPDATE impact_result SET rule_versions = rule_versions - 'IRA-IMP-01' WHERE asset_id = 900103;
SELECT pg_temp.ok(pg_temp.impact_reasons() = 'rule added', '…one missing IRA-IMP-01 is flagged ''rule added''');
DELETE FROM asset WHERE asset_id = 900103;
SELECT pg_temp.expect_fail('second result for the same asset/scenario/policy', $q$INSERT INTO impact_result (asset_id, policy_code, status, rule_versions, evaluated_at) VALUES (900101,'IRA','not_in_scope','{"IRA-ELIG-01":1}',now())$q$);
SELECT pg_temp.expect_fail('calculated without a lifetime', $q$INSERT INTO impact_result (asset_id, policy_code, status, by_year, rule_versions, evaluated_at) SELECT 900102,'IRA','calculated',by_year,rule_versions,now() FROM impact_result WHERE asset_id = 900101$q$);
SELECT pg_temp.expect_fail('calculated with 14 years', $q$INSERT INTO impact_result (asset_id, policy_code, status, lifetime_at_risk_usd, lifetime_pct, by_year, rule_versions, evaluated_at) SELECT 900102,'IRA','calculated',1,0.1,by_year - 0,rule_versions,now() FROM impact_result WHERE asset_id = 900101$q$);
SELECT pg_temp.expect_fail('not in scope with a lifetime', $q$INSERT INTO impact_result (asset_id, policy_code, status, lifetime_at_risk_usd, lifetime_pct, rule_versions, evaluated_at) VALUES (900102,'IRA','not_in_scope',1,0.1,'{"IRA-ELIG-01":1}',now())$q$);
SELECT pg_temp.expect_fail('share above 100%', $q$INSERT INTO impact_result (asset_id, policy_code, status, lifetime_at_risk_usd, lifetime_pct, by_year, rule_versions, evaluated_at) SELECT 900102,'IRA','calculated',1,1.5,by_year,rule_versions,now() FROM impact_result WHERE asset_id = 900101$q$);
SELECT pg_temp.expect_fail('empty rule_versions', $q$INSERT INTO impact_result (asset_id, policy_code, status, rule_versions, evaluated_at) VALUES (900102,'IRA','not_in_scope','{}',now())$q$);

UPDATE policy_rule SET params = jsonb_set(params, '{non_famp_discount}', '0.25') WHERE rule_id = 'IRA-IMP-01';   -- rolled back at the end
SELECT pg_temp.ok(pg_temp.impact_reasons() = 'rule changed' AND pg_temp.elig_outdated() = 0,
             'IRA-IMP-01 change flags the impact result only (''rule changed'')');
UPDATE impact_result SET rule_versions = jsonb_set(rule_versions, '{IRA-IMP-01}', '2') WHERE asset_id = 900101;
UPDATE eligibility_result SET evaluated_at = '2026-12-03T11:00:00+00:00' WHERE asset_id = 900101;
SELECT pg_temp.ok(pg_temp.impact_reasons() = 'eligibility re-run', '''eligibility re-run'' when the times differ');
UPDATE impact_result SET evaluated_at = '2026-12-03T11:00:00+00:00' WHERE asset_id = 900101;
UPDATE asset SET updated_at = '2026-12-03T12:00:00+00:00' WHERE asset_id = 900101;
SELECT pg_temp.ok(pg_temp.impact_reasons() = 'asset changed', 'eligibility reasons pass through (''asset changed'')');

SELECT '--- past assessments (read-only)';
INSERT INTO assessment (asset_id, label, assessed_at, kept_by, snapshot) VALUES
  (900101, 'assessed', '2026-12-03T11:00:00+00:00', '900042', '{"inputs": [], "documents": [{"document_id": 900110}], "eligibility": [{"policy_code": "IRA"}], "impact": [], "rules": []}'),
  (900101, 'data_only', NULL, '900042', '{"inputs": [{}], "documents": [], "eligibility": [], "impact": [], "rules": []}');
INSERT INTO assessment_document (assessment_id, document_id)
SELECT min(assessment_id), 900110 FROM assessment WHERE asset_id = 900101;
SELECT pg_temp.expect_fail('assessed without results', $q$INSERT INTO assessment (asset_id, label, assessed_at, kept_by, snapshot) VALUES (900101,'assessed',now(),'900042','{"inputs": [], "documents": [], "eligibility": [], "impact": [], "rules": []}')$q$);
SELECT pg_temp.expect_fail('snapshot missing ''rules''', $q$INSERT INTO assessment (asset_id, label, kept_by, snapshot) VALUES (900101,'data_only','900042','{"inputs": [], "documents": [], "eligibility": [], "impact": []}')$q$);
SELECT pg_temp.expect_fail('data only with an assessed time', $q$INSERT INTO assessment (asset_id, label, assessed_at, kept_by, snapshot) VALUES (900101,'data_only',now(),'900042','{"inputs": [], "documents": [], "eligibility": [], "impact": [], "rules": []}')$q$);
SELECT pg_temp.expect_fail('setting assessment_id by hand', $q$INSERT INTO assessment (assessment_id, asset_id, label, kept_by, snapshot) VALUES (900199,900101,'data_only','900042','{"inputs": [], "documents": [], "eligibility": [], "impact": [], "rules": []}')$q$);
SELECT pg_temp.expect_fail('editing a past assessment', $q$UPDATE assessment SET kept_by = 'x' WHERE asset_id = 900101$q$);
SELECT pg_temp.expect_fail('deleting a past assessment', $q$DELETE FROM assessment WHERE asset_id = 900101$q$);
SELECT pg_temp.expect_fail('unlinking its document', $q$DELETE FROM assessment_document WHERE document_id = 900110$q$);
SELECT pg_temp.expect_fail('deleting a document a past assessment used', $q$DELETE FROM document WHERE document_id = 900110$q$);
DELETE FROM document WHERE document_id = 900112;
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM document WHERE document_id = 900112), 'a document no past assessment used can still be deleted');
UPDATE document SET replaced_at = '2026-12-03T12:00:00+00:00' WHERE document_id = 900110;     -- re-upload into its slot
INSERT INTO document (document_id, asset_id, file_name, size_bytes, suffix, macro_enabled, uploaded_at)
VALUES (900111, 900101, 'test cdp v2.pdf', 1, '.pdf', 0, '2026-12-03T12:00:00+00:00');
SELECT pg_temp.ok((SELECT string_agg(document_id::text, ',') FROM document WHERE asset_id = 900101 AND replaced_at IS NULL) = '900111'
                  AND EXISTS (SELECT 1 FROM document WHERE document_id = 900110),
             're-uploading a used document keeps it as replaced; the slot shows only the new one');
DELETE FROM asset WHERE asset_id = 900101;
SELECT pg_temp.ok((SELECT count(*) FROM assessment WHERE asset_id = 900101)
                  + (SELECT count(*) FROM assessment_document WHERE document_id IN (900110, 900111))
                  + (SELECT count(*) FROM document WHERE asset_id = 900101)
                  + (SELECT count(*) FROM impact_result WHERE asset_id = 900101)
                  + (SELECT count(*) FROM eligibility_result WHERE asset_id = 900101) = 0,
             'deleting the asset removes its assessments, links, documents and results');
ROLLBACK;
