-- ════════════════════════════════════════════════════════════════════════════
-- Takeda PVO · Eligibility page · base data (run ONCE, manually)                     23 Nov 2026
-- Works on PostgreSQL (production) and SQLite (local): plain INSERTs, JSON as text literals.
-- Preferred: `python db/init_db.py --seed-eligibility` (loads it only when `policy` is empty).
-- By hand, after the table definitions:  psql -v ON_ERROR_STOP=1 -f "eligibility seed data.sql"
--                                   sqlite3 -bail <db> < "eligibility seed data.sql"
-- Running it a second time fails on the primary key and changes nothing (one transaction).
-- Later changes: write a small UPDATE script; the policy_rule trigger raises the rule's version,
-- so assessments run on the old rule show up in eligibility_outdated (C-11).
-- Parameter meanings: "eligibility rules analysis.md" §7.3. Decision trees: §5.
-- ════════════════════════════════════════════════════════════════════════════

BEGIN;
INSERT INTO policy (policy_code, policy_name, region, version_label, sources) VALUES
 ('IRA', 'Medicare price negotiation', 'US', 'IRA CMS v3.2',
  '[{"title": "CMS – Medicare Drug Price Negotiation Program: regulations, guidance and policy documents", "url": "https://www.cms.gov/initiatives/medicare-prescription-drug-affordability/overview/medicare-drug-price-negotiation-program/regulations-guidance-policy-documents"}, {"title": "CMS – Final Guidance for IPAY 2028", "url": "https://www.cms.gov/files/document/ipay-2028-final-guidance.pdf"}]'),
 ('MFN', 'Most Favored Nation pricing', 'US', 'MFN CMS v1.8',
  '[{"title": "Executive Order – Delivering Most-Favored-Nation Prescription Drug Pricing to American Patients", "url": "https://www.whitehouse.gov/presidential-actions/2025/05/delivering-most-favored-nation-prescription-drug-pricing-to-american-patients/"}, {"title": "CMS – GENEROUS model", "url": "https://www.cms.gov/priorities/innovation/innovation-models/generous"}, {"title": "CMS – GLOBE model", "url": "https://www.cms.gov/priorities/innovation/innovation-models/globe"}, {"title": "Federal Register – GLOBE model (23 Dec 2025)", "url": "https://www.federalregister.gov/documents/2025/12/23/2025-23702/global-benchmark-for-efficient-drug-pricing-globe-model"}, {"title": "Federal Register – GLOBE model (2 Oct 2026)", "url": "https://www.federalregister.gov/documents/2026/10/02/2026-20281/global-benchmark-for-efficient-drug-pricing-globe-model#h-10"}, {"title": "CMS – GUARD model", "url": "https://www.cms.gov/priorities/innovation/innovation-models/guard"}, {"title": "Federal Register – GUARD model (23 Dec 2025)", "url": "https://www.federalregister.gov/documents/2025/12/23/2025-23705/guarding-us-medicare-against-rising-drug-costs-guard-model#h-61"}]'),
 ('JCA', 'EU Joint Clinical Assessment', 'EU', 'JCA EC v2.1',
  '[{"title": "Regulation (EU) 2021/2282 on health technology assessment (15 Dec 2021)", "url": "https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=CELEX:32021R2282"}, {"title": "European Commission – Joint clinical assessments", "url": "https://health.ec.europa.eu/health-technology-assessment/implementation-regulation-health-technology-assessment/joint-clinical-assessments_en"}, {"title": "Implementing Regulation (EU) 2024/1381", "url": "https://eur-lex.europa.eu/eli/reg_impl/2024/1381/oj/eng"}, {"title": "European Commission – Joint scientific consultations", "url": "https://health.ec.europa.eu/health-technology-assessment/implementation-regulation-health-technology-assessment/joint-scientific-consultations_en"}]'),
 ('EU-GPL', 'EU General Pharmaceutical Legislation', 'EU', 'EU-GPL EC v1.2',
  '[{"title": "EUR-Lex – Legislative procedure tracker 2023/0131", "url": "https://eur-lex.europa.eu/procedure/EN/2023_131#2023-04-26_ADP_PROPLEG_byCOM"}, {"title": "Council of the EU – Position of the Council (29 Sep 2026)", "url": "https://data.consilium.europa.eu/doc/document/ST-13768-2026-INIT/en/pdf"}, {"title": "Council of the EU – Draft Regulation (29 Sep 2026)", "url": "https://data.consilium.europa.eu/doc/document/ST-7105-2026-REV-2/en/pdf"}, {"title": "Council of the EU – Draft Directive (29 Sep 2026)", "url": "https://data.consilium.europa.eu/doc/document/ST-7106-2026-REV-2/en/pdf"}]');

INSERT INTO policy_rule (rule_id, policy_code, step, rule_name, rule_kind, pass_text, fail_text, params) VALUES
 -- IRA-ELIG-01 · Medicare population (E-04)
 ('IRA-ELIG-01', 'IRA', 1, 'Medicare population', 'check',
  'Yes',
  'No Medicare population',
  '{"payer_mix_above": 0}'),
 -- IRA-ELIG-02 · Medicare coverage (E-05)
 ('IRA-ELIG-02', 'IRA', 2, 'Medicare coverage', 'check',
  '{part_label}',
  'Excluded: inpatient (Medicare Part A)',
  '{"part_a_options": ["Inpatient (Medicare Part A)"], "part_b_options": ["Outpatient, HCP-administered (Medicare Part B)"], "part_d_options": ["Outpatient, patient-administered (Medicare Part D)"]}'),
 -- IRA-ELIG-03 · Non-orphan indication (E-06)
 ('IRA-ELIG-03', 'IRA', 3, 'Non-orphan indication', 'check',
  'Indication {n} is non-orphan',
  'All indications are FDA orphan-designated',
  '{"non_orphan_value": "No"}'),
 -- IRA-ELIG-04 · Medicare spend above threshold (E-02, E-03, E-07)
 ('IRA-ELIG-04', 'IRA', 4, 'Medicare spend above threshold', 'check',
  'Medicare spend ${spend}M in {spend_year} is above the ${threshold}M threshold',
  'Medicare spend stays below the threshold',
  '{"threshold_usd": {"2026": 206680891}, "threshold_growth_rate": 0.0263, "spend_year_offset": -1, "duration_cap_months": 12, "note_outside_forecast": "Selection year is outside the 15-year forecast"}'),
 -- IRA-ELIG-05 · Selection timeline (E-09)
 ('IRA-ELIG-05', 'IRA', 5, 'Selection timeline', 'information',
  'MFP eligibility Feb {selection_year} · MFP application Jan {mfp_application_year}',
  NULL,
  '{"small_molecule_value": "Small molecule", "months_small_molecule": 84, "months_other": 132, "selection_month": 2, "mfp_effective_offset_years": 2}'),
 -- IRA-ELIG-06 · No generic or biosimilar before selection (E-08; generic year per Input Fields 20261120 / Demo UI v11)
 ('IRA-ELIG-06', 'IRA', 6, 'No generic or biosimilar before selection', 'check',
  'Generic entry {generic_year} is after selection {selection_year}',
  'Generic entry {generic_year} is on or before selection {selection_year}',
  '{}'),
 -- MFN-ELIG-01 · Launch region (E-11)
 ('MFN-ELIG-01', 'MFN', 1, 'Launch region', 'check',
  'Global launch (US and EU)',
  '{category}-only launch',
  '{"us_markets": ["US"], "eu_markets": ["Germany", "France", "Spain", "Italy", "Other EU markets"], "required_launch_category": "global"}'),
 -- MFN-ELIG-02 · Medicare population (E-12)
 ('MFN-ELIG-02', 'MFN', 2, 'Medicare population', 'check',
  'Yes',
  'No Medicare population',
  '{"payer_mix_above": 0}'),
 -- MFN-ELIG-03 · Coverage and MFN model (E-13)
 ('MFN-ELIG-03', 'MFN', 3, 'Coverage and MFN model', 'check',
  '{part} → {model}',
  'Excluded: inpatient (Medicare Part A)',
  '{"part_a_options": ["Inpatient (Medicare Part A)"], "part_b_options": ["Outpatient, HCP-administered (Medicare Part B)"], "part_d_options": ["Outpatient, patient-administered (Medicare Part D)"], "part_b_model": "GLOBE", "part_d_model": "GUARD"}'),
 -- MFN-ELIG-04 · Medicare spend above threshold (E-14)
 ('MFN-ELIG-04', 'MFN', 4, 'Medicare spend above threshold', 'check',
  'Medicare spend ${spend}M in {spend_year} is above the ${threshold}M {part} threshold',
  'Medicare spend stays below the ${threshold}M {part} threshold',
  '{"threshold_part_b_usd": 100000000, "threshold_part_d_usd": 69000000}'),
 -- MFN-ELIG-05 · Therapeutic class (E-15)
 ('MFN-ELIG-05', 'MFN', 5, 'Therapeutic class', 'check',
  '{class} (covered class)',
  'None of the following (not a covered class)',
  '{"excluded_classes": ["None of the following"], "note_unknown": "Unknown (treated as covered)"}'),
 -- MFN-ELIG-06 · Not cell & gene therapy or plasma-derived (E-16)
 ('MFN-ELIG-06', 'MFN', 6, 'Not cell & gene therapy or plasma-derived', 'check',
  '{modality} (not excluded)',
  'Excluded: {modality}',
  '{"excluded_modalities": ["Biologic – plasma-derived", "Cell & gene therapy"]}'),
 -- MFN-ELIG-07 · Non-orphan indication (NEW (orphan exclusion))
 ('MFN-ELIG-07', 'MFN', 7, 'Non-orphan indication', 'check',
  'Indication {n} is non-orphan',
  'All indications are FDA orphan-designated',
  '{"non_orphan_value": "No"}'),
 -- JCA-SCOPE-01 · New oncology active substance (E-18)
 ('JCA-SCOPE-01', 'JCA', 1, 'New oncology active substance', 'trigger',
  'Triggers: oncology indication',
  'Not triggered',
  '{"cancer_values": ["Yes", "Uncertain"], "maa_from": "2025-01", "note_uncertain": "(answer \"Uncertain\", treated as Yes)"}'),
 -- JCA-SCOPE-02 · Advanced therapy (ATMP) (E-19)
 ('JCA-SCOPE-02', 'JCA', 2, 'Advanced therapy (ATMP)', 'trigger',
  'Triggers: advanced therapy',
  'Not triggered',
  '{"atmp_modalities": ["Cell & gene therapy"]}'),
 -- JCA-SCOPE-03 · Orphan medicine (from 2028) (E-20)
 ('JCA-SCOPE-03', 'JCA', 3, 'Orphan medicine (from 2028)', 'trigger',
  'Triggers: orphan medicine, MAA {maa_year}',
  'Not triggered',
  '{"orphan_values": ["Orphan", "Breakthrough Orphan"], "maa_from": "2028-01"}'),
 -- JCA-SCOPE-04 · Any new active substance (from 2030) (E-21)
 ('JCA-SCOPE-04', 'JCA', 4, 'Any new active substance (from 2030)', 'trigger',
  'Triggers: MAA {maa_from_year} or later',
  'Not triggered',
  '{"maa_from": "2030-01"}'),
 -- JCA-SCOPE-05 · New indication of an assessed product (E-22)
 ('JCA-SCOPE-05', 'JCA', 5, 'New indication of an assessed product', 'trigger',
  'Triggers: Indication {n} is in scope',
  'Not triggered',
  '{}'),
 -- GPL-ELIG-01 · New EU MAA, Dec 2026 – Dec 2028 (E-23)
 ('GPL-ELIG-01', 'EU-GPL', 1, 'New EU MAA, Dec 2026 – Dec 2028', 'window',
  'Partially in scope (MAA {maa_month})',
  NULL,
  '{"maa_from": "2026-12", "maa_to": "2028-12"}'),
 -- GPL-ELIG-02 · New EU MAA from Jan 2029 (E-23)
 ('GPL-ELIG-02', 'EU-GPL', 2, 'New EU MAA from Jan 2029', 'window',
  'Fully in scope (MAA {maa_month})',
  'Not in scope: no EU MAA planned',
  '{"maa_from": "2029-01", "note_before_window": "Not in scope: first EU MAA before Dec 2026"}');

COMMIT;
