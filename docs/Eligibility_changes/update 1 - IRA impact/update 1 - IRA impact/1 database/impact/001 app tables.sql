-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Update 1 · 001 (app tables) · PostgreSQL and SQLite   3 Dec 2026, revised 7 Dec 2026
--   Part 1 · U1-04 Mode of Administration options: new Part A / B / D texts, new option "None of the above" (input_option, input_value)
--   Part 2 · U1-07 document.replaced_at (a re-uploaded document that a past assessment used is kept, not deleted)
-- Run by `init_db.py --apply-update-1` (impact_schema.apply_update_1) right after "001 ira rules …sql", in the SAME
-- transaction, so the catalogue, the stored values, the rule parameters and the column change together.
-- ════════════════════════════════════════════════════════════════════════════

-- ── Part 1 · option texts ──────────────────────────────────────────────────
-- input_option.value is the plain option text; (input_id, value) is unique. input_value.value is JSON text: a select
-- holds the quoted option string, an unresolved conflict holds a JSON list of them; replacing the quoted string covers both.
-- Each old text gets the same pair of statements, so the result is right whether or not the new text is already in
-- input_option (it is if the catalogue was re-seeded from the new catalogue source before this ran):
--   1. rename the old option, unless the new one exists;   2. delete the old option if it is still there.
-- "Inpatient (Medicare Part B)" is an older wrong text for the inpatient option; it maps to Part A as well.
-- input_value.updated_at is NOT changed: the new IRA-ELIG-02 / MFN-ELIG-03 versions already flag every assessed asset.
-- Also change the same texts in the app's catalogue source (the spec input / input_option are seeded from) and in the
-- CDP extraction spec, in the same release (HANDOVER §3), or a re-seed or a re-extraction brings the old texts back.
-- If your PostgreSQL input_value.value column is jsonb instead of text, use value::text in replace() and cast back.

-- Part A (two old texts)
UPDATE input_option SET value = 'Medicare Part A (e.g., inpatient drugs)'
 WHERE value = 'Inpatient (Medicare Part A)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage')
   AND NOT EXISTS (SELECT 1 FROM input_option o WHERE o.input_id = input_option.input_id AND o.value = 'Medicare Part A (e.g., inpatient drugs)');
DELETE FROM input_option
 WHERE value = 'Inpatient (Medicare Part A)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
UPDATE input_option SET value = 'Medicare Part A (e.g., inpatient drugs)'
 WHERE value = 'Inpatient (Medicare Part B)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage')
   AND NOT EXISTS (SELECT 1 FROM input_option o WHERE o.input_id = input_option.input_id AND o.value = 'Medicare Part A (e.g., inpatient drugs)');
DELETE FROM input_option
 WHERE value = 'Inpatient (Medicare Part B)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
-- Part B
UPDATE input_option SET value = 'Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))'
 WHERE value = 'Outpatient, HCP-administered (Medicare Part B)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage')
   AND NOT EXISTS (SELECT 1 FROM input_option o WHERE o.input_id = input_option.input_id AND o.value = 'Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))');
DELETE FROM input_option
 WHERE value = 'Outpatient, HCP-administered (Medicare Part B)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
-- Part D
UPDATE input_option SET value = 'Medicare Part D (e.g., outpatient, patient-administered drugs)'
 WHERE value = 'Outpatient, patient-administered (Medicare Part D)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage')
   AND NOT EXISTS (SELECT 1 FROM input_option o WHERE o.input_id = input_option.input_id AND o.value = 'Medicare Part D (e.g., outpatient, patient-administered drugs)');
DELETE FROM input_option
 WHERE value = 'Outpatient, patient-administered (Medicare Part D)'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');

-- "None of the above" (new 4th option, primary coverage is none of Part A / B / D): add it unless a re-seed already did.
-- position = after the last option; the catalogue re-seed on the next start sets the final order from the catalogue source.
-- If your input_option has more NOT NULL columns than input_id / position / value, add them here.
INSERT INTO input_option (input_id, position, value)
SELECT n.input_id, (SELECT COALESCE(MAX(o.position), 0) + 1 FROM input_option o WHERE o.input_id = n.input_id), 'None of the above'
  FROM input n
 WHERE n.id = 'mode_of_administration_medicare_coverage'
   AND NOT EXISTS (SELECT 1 FROM input_option o WHERE o.input_id = n.input_id AND o.value = 'None of the above');

-- Stored values (an asset's chosen option)
UPDATE input_value SET value = replace(value, '"Inpatient (Medicare Part A)"', '"Medicare Part A (e.g., inpatient drugs)"')
 WHERE value LIKE '%"Inpatient (Medicare Part A)"%'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
UPDATE input_value SET value = replace(value, '"Inpatient (Medicare Part B)"', '"Medicare Part A (e.g., inpatient drugs)"')
 WHERE value LIKE '%"Inpatient (Medicare Part B)"%'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
UPDATE input_value SET value = replace(value, '"Outpatient, HCP-administered (Medicare Part B)"', '"Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME))"')
 WHERE value LIKE '%"Outpatient, HCP-administered (Medicare Part B)"%'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');
UPDATE input_value SET value = replace(value, '"Outpatient, patient-administered (Medicare Part D)"', '"Medicare Part D (e.g., outpatient, patient-administered drugs)"')
 WHERE value LIKE '%"Outpatient, patient-administered (Medicare Part D)"%'
   AND input_id = (SELECT input_id FROM input WHERE id = 'mode_of_administration_medicare_coverage');

-- ── Part 2 · document.replaced_at ──────────────────────────────────────────
-- Uploading a file into a slot that already has one replaces the old document (app rule). A document that a past
-- assessment used cannot be deleted (assessment_document trigger), so the upload code does this, in one transaction:
--   old document in assessment_document  → UPDATE document SET replaced_at = <now, same format as uploaded_at>
--   otherwise                            → DELETE it, as today
-- then inserts the new document. Every app query that lists or extracts an asset's documents adds
-- `AND replaced_at IS NULL`. Replaced rows are only read through past assessments.
-- TEXT like the app's uploaded_at; if your PostgreSQL uploaded_at is timestamptz, make this timestamptz too.
ALTER TABLE document ADD COLUMN replaced_at TEXT;
