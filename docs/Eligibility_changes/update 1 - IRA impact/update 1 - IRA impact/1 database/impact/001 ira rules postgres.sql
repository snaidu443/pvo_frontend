-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Update 1 · 001 · one-time rule changes · PostgreSQL (production)   3 Dec 2026, revised 7 Dec 2026
-- Changes (see CHANGELOG.md): U1-01 rule kind 'calculation' · U1-02 IRA threshold keyed 2025 · U1-03 IRA-ELIG-07
-- plasma-derived at step 4 · U1-04 Mode of Administration options (IRA-ELIG-02, MFN-ELIG-03) · U1-05 IRA-IMP-01.
-- Run ONCE on a database that has the eligibility tables and base data (20 rules):
--     python db/init_db.py --apply-update-1        (or by hand: psql -v ON_ERROR_STOP=1 -f "001 ira rules postgres.sql")
-- One transaction. A second run by hand fails on the IRA-ELIG-07 primary key and changes nothing; --apply-update-1
-- skips it when IRA-IMP-01 already exists. The policy_rule trigger raises the version of every changed rule, so every
-- assessed asset shows "Re-assessment needed" afterwards (intended: the IRA rules changed).
-- SQLite twin: "001 ira rules sqlite.sql" (same data section; test_impact_schema.py checks they match).
-- ════════════════════════════════════════════════════════════════════════════

BEGIN;

-- U1-01 · rule_kind 'calculation' (impact settings: they compute, they do not pass or fail, so no fail text).
-- Drops whichever rule_kind checks exist (their names differ between an old and a new install), then adds the named ones.
DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint
           WHERE conrelid = 'policy_rule'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) LIKE '%rule_kind%' LOOP
    EXECUTE format('ALTER TABLE policy_rule DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE policy_rule
  ADD CONSTRAINT policy_rule_rule_kind_check CHECK (rule_kind IN ('check','information','trigger','window','calculation')),
  ADD CONSTRAINT policy_rule_fail_text_check CHECK (rule_kind IN ('information','window','calculation') OR fail_text IS NOT NULL);
-- (eligibility_outdated: the replaced "eligibility schema postgres.sql" re-creates it on every start with the U1-01 line.)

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
