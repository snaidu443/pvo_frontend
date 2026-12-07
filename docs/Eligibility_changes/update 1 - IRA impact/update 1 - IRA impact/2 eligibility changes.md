# 2 · Eligibility changes (Update 1)

Changes to the eligibility page you built from the base zip. Everything in the base `HANDOVER.md` and `eligibility rules analysis.md` still applies **unless a change below replaces it**. The database side of U1-01…U1-05 is in `1 database/` (HANDOVER.md §3). The IRA rules here and the impact calculation share one calculation (`3 impact engine/IMPACT_ENGINE.md` §2, `ira_reference.py`).

## Base analysis sections that Update 1 replaces

`eligibility rules analysis.md` (base) is history plus specification. Where it and Update 1 differ, **Update 1 wins**:

| Base analysis section | What is now out of date | Use instead |
|---|---|---|
| §1 Summary; §5.1 IRA tree | IRA has 6 steps; examples with the 2026 threshold key | U1-03 (7 steps), U1-02 (threshold table) |
| §3 What is in code and what is in data | rule kinds without `calculation` | U1-01, U1-11 |
| §4 Shared calculations | threshold keyed 2026 and its examples; each indication's own Year 1; "a missing or year-only month counts as January" (still true for the stored value, but now also flagged) | U1-02, U1-08, U1-09 |
| §5.2 MFN tree | Mode of Administration option texts; the new "None of the above" option at the coverage step | U1-04 (MFN logic otherwise unchanged until Update 2) |
| §6 Statuses and wording | IRA step list | U1-03, U1-21 |
| §7.3 Parameter reference | IRA-ELIG-02 / MFN-ELIG-03 option texts; IRA-ELIG-04 threshold key; no IRA-ELIG-07, `none_options`, `none_fail_text`, IRA-IMP-01 | `1 database/impact/001 ira rules *.sql` (exact values), `rules after update 1.sqlite`, IMPACT_ENGINE.md §3 |
| §8 Inputs | the list of 20 inputs is unchanged; only the Mode of Administration options change (new texts + "None of the above") | U1-04 |
| §9 Open items | assumption "a blank year counts as 0" | U1-10 |
| §10 Changes needed in the app | "Inpatient (Medicare Part A)" text | U1-04 |
| §11.4 Saved results | Start New Assessment deletes results | U1-13 |
| Appendix A / B | decision history and old demo notes | history only; nothing to build from them |

## Release order (one deploy window)

The engine fails closed, so a half-done release refuses runs; it never produces wrong results. Do it in this order:
1. Announce a short downtime window. No app mechanism is needed: a run attempted mid-release gets `503` or `422`, never a wrong result.
2. Deploy all code at once: engine, API, UI, **and** the catalogue source (`structx/specs/inputs.json` and `testing/make_inputs.py`, U1-04 and IMPACT_ENGINE.md §6) and the CDP extraction spec (U1-04, U1-09). Set the app setting `UPDATE_1_RELEASED_AT` to the deploy time (U1-08).
3. Replace the two eligibility schema files, add `impact/`, apply the init_db patch, start once. The start re-seeds the catalogue from the new source (the app's upsert by `id`), so the new option texts and the two competitor inputs appear now; `001 app tables.sql` copes with that.
4. `python db/init_db.py --apply-update-1`. In one transaction it runs the rule changes, the Mode of Administration texts in the catalogue and in stored values (U1-04), and adds `document.replaced_at` (U1-13).
5. Run the tests (HANDOVER.md §4), then reopen.

## U1-02 · IRA threshold keyed by selection year 2025

Replaces base §4.3 (threshold line), the example in base §3 "Changing a rule later", and the example `display_text` in base §4.5.

- `IRA-ELIG-04.params.threshold_usd` = `{"2025": 206680891}` (was `"2026"`).
- Growth rate `0.0263` and `spend_year_offset` −1 are unchanged: selection year S is tested on the Medicare spend of S − 1.
- Threshold(S) = `threshold_usd[k]` × 1.0263^(S − k), with k = the latest key ≤ S (for S before the first key, the first key).

| Selection year S | Threshold (the spend of S − 1 must be above it) |
|---|---|
| 2025 | $206,680,891 |
| 2026 | $212,116,598 |
| 2030 | $235,327,114 |
| 2038 | $289,645,377 |
| 2041 | $313,104,701 |

- **Every threshold rises one growth step (+2.63%).** Your own base tests with spend between the old and new thresholds now give a later S. For example, base §4.5's "Medicare spend $310M in 2040 is above the $305.1M threshold" is no longer above: threshold(2041) is now $313.1M. The new example `display_text` is "Medicare spend $320.0M in 2040 is above the $313.1M threshold".
- To add a newly published value later, key it by **selection** year (the value below is illustrative): `UPDATE policy_rule SET params = json_set(params, '$.threshold_usd."2027"', 217695265) WHERE rule_id = 'IRA-ELIG-04';`. PostgreSQL: `jsonb_set(params, '{threshold_usd,2027}', '217695265')`.

## U1-03 · IRA-ELIG-07 "Not plasma-derived" at step 4

Replaces the IRA tree in base §4.4 (6 steps → 7).

| Step | Rule | Not met when | Texts (pass / fail) |
|---|---|---|---|
| 1 | IRA-ELIG-01 Medicare population | unchanged | unchanged |
| 2 | IRA-ELIG-02 Medicare coverage | Part A, or "None of the above" (U1-04) | `{part_label}` / "Excluded: inpatient (Medicare Part A)", or `none_fail_text` for "None of the above" |
| 3 | IRA-ELIG-03 Non-orphan indication | unchanged | unchanged |
| **4** | **IRA-ELIG-07 Not plasma-derived** | Therapeutic Modality (asset) is in `excluded_modalities` (`["Biologic – plasma-derived"]`) | "Not plasma-derived ({modality})" / "Excluded: {modality}" |
| 5 | IRA-ELIG-04 Medicare spend above threshold | unchanged (U1-02 threshold) | unchanged |
| 6 | IRA-ELIG-05 Selection timeline | information, always Pass | unchanged |
| 7 | IRA-ELIG-06 No generic before selection | G ≤ S | unchanged: "Generic entry {generic_year} is on or before selection {selection_year}" |

- Rule IDs are not renumbered: the page shows IRA-ELIG-07 at step 4. Always order by `step`, never by rule ID.
- As before, every step must pass in order; after the first Not met, later steps are `not_evaluated`.
- New placeholder: `{modality}` = the Therapeutic Modality option text.
- Test: modality "Biologic – plasma-derived" → Not met at step 4, reason "Excluded: Biologic – plasma-derived", steps 5–7 not evaluated.

## U1-04 · Mode of Administration options *(revised 7 Dec 2026)*

Replaces base §4.1 (example "Inpatient (Medicare Part A)") and the base §7 first bullet. The input is the asset's **primary** administration setting and Medicare coverage: one option per asset.

| Old option text | New option text |
|---|---|
| Inpatient (Medicare Part A) — also the older "Inpatient (Medicare Part B)" | Medicare Part A (e.g., inpatient drugs) |
| Outpatient, HCP-administered (Medicare Part B) | Medicare Part B (e.g., outpatient, HCP-administered drugs, and drugs used with durable medical equipment (DME)) |
| Outpatient, patient-administered (Medicare Part D) | Medicare Part D (e.g., outpatient, patient-administered drugs) |
| — (new, 4th option) | None of the above |

- **Database:** `--apply-update-1` runs `001 app tables.sql`. It changes `input_option` and every stored `input_value`, including open conflict lists, and does not touch `updated_at`. `001 ira rules` sets IRA-ELIG-02 and MFN-ELIG-03 to the new texts.
- **Code, same release:** the app re-seeds `input` / `input_option` from `structx/specs/inputs.json` on every start, and `testing/make_inputs.py` writes that file from the input workbook, which still has the old texts. So:
  - in `make_inputs.py`, map the 3 old texts to the new ones for `mode_of_administration_medicare_coverage` (its options **and** its `expected` cell) and add **"None of the above"** as option 4, so a re-export keeps them; then re-export `inputs.json`. Options in order: the 3 new texts above, then "None of the above". Explanation text: "Input the primary mode of administration and expected Medicare coverage type";
  - change the same texts in the CDP extraction spec and add "None of the above" (the allowed values for `mode_of_administration_medicare_coverage`).

  Otherwise a re-seed or re-extraction brings the old texts back. Then run `test_impact_schema.py` with `PVO_APP_DB` set: it fails until the catalogue matches.
- **"None of the above"** (new parameters `none_options` ["None of the above"] and `none_fail_text` "Excluded: no Medicare Part B or Part D coverage", on **both** IRA-ELIG-02 and MFN-ELIG-03, because the input is shared):
  - test order in both coverage steps: `part_a_options` → `none_options` → `part_b_options` / `part_d_options`;
  - a value in `none_options` → the coverage step is **Not met** with `none_fail_text`; the policy is Not in scope; later steps are `not_evaluated` (IRA: steps 3–7; MFN: steps 4–7);
  - IRA impact: `impact_result` is `not_in_scope` and the Asset Value IRA bar is 0 (IMPACT_ENGINE.md §3: impact only when IRA is in scope).
- **No "Both Medicare Part B and Part D" option.** It is not part of this input; do not add it.
- `{part_label}`: Part B → "Part B (HCP-administered)", Part D → "Part D" (the base code constants, unchanged).
- A stored value that matches none of the lists (after U1-26 normalising) is a data error. Refuse the run with `422 {"invalid": [...]}` (IMPACT_ENGINE.md §10); never guess.

## U1-08 · One calendar per asset

Replaces base §4.3 "Revenue on the calendar" (each indication's Year 1 = its own US launch).

- **Year 1 of every Year 1–15 series** = the asset's **first US launch year**. This covers each indication's US revenue, population and market share, the asset's WAC, and the ex-US series.
  - First US launch year = the earliest, over the included US-launched indications, of each indication's US Launch Timing **year**, or its US FDA approval **year** when it has no launch entered (US Launch Timing is optional). This is the client model's rule.
  - Year n = Year 1 + n − 1; last year = Year 1 + 14.
- It applies wherever a series is read, so **MFN spend by year uses it too**. MFN's rules are otherwise unchanged until Update 2.
- The 15-year window, "outside the 15-year forecast" and the impact years use this calendar. The UI keeps the labels "Year 1–15".
- A later indication has blank (= 0) years before its own launch.
- The IRA clock still starts at US FDA **approval** (base §4.3, unchanged).
- Example: Indication 1 launches 2028, Indication 2 launches 2031 → Year 1 = 2028 for both. Indication 2's Years 1–3 (2028–2030) are blank; its first revenue is Year 4 (2031).
- Example with a missing launch: Indication A launches 2030; Indication B is approved 2028 with no launch entered → Year 1 = 2028 (B counts with its approval year).
- **Existing data:** under the base rule, a later indication's Year 1 was its own launch year, so its stored series may be shifted. Do not shift values automatically. Instead show a notice, computed when the Inputs page loads (no new table or column):
  - an included US-launched indication **needs re-checking** when its US launch year (approval year if launch is blank) is after the asset's Year 1 **and** it has a value for `expected_usa_yoy_revenue_year_1_15`, `size_of_usa_yoy_addressable_population_year_1_15` or `expected_usa_yoy_market_share_year_1_15` whose `input_value.updated_at` is before the app setting `UPDATE_1_RELEASED_AT` (the deploy time, release step 2);
  - while any indication of the asset needs re-checking, show the notice text in 4 ui.md U1-22, naming those indications;
  - saving a value stamps a newer `updated_at`; an indication drops out once none of those values is older than the setting, and the notice disappears when no indication is left.

  On test data, simply re-enter the values.

## U1-09 · Low Confidence when an approval month is assumed

Extends base §4.2 (`year_month` shape) and the base §7 quarter-date bullet.

- **Value shape.** `year_month` values gain two optional keys: `{"year": 2028, "month": 1, "month_assumed": true, "month_range": [1, 3]}`.
  - Quarter only → stored month = the first month of the quarter (as base §7); `month_range` = the quarter's 3 months.
  - Year only → month 1, `month_range` [1, 12]. **A stored value with `month` null** (older data) is read as year only: month 1, assumed, range [1, 12].
  - A full date → no `month_assumed` key, or `false`.
  - Values converted from a quarter before Update 1 carry no marker, so they cannot flag. Accept this; a re-extraction or edit sets the marker.
- **Who sets it:**
  - CDP extraction (spec change, same release), when only a quarter or a year is found;
  - the Inputs page, when the user picks "Quarter" or "Year only" (4 ui.md U1-22).
- **Engine:** IMPACT_ENGINE.md §3 step 19. Only the **US FDA approval** dates are varied. The result object, with the compared keys `status`, `reason`, `clock_year`, `selection_year`, `mfp_year`, `tier` and the month names, goes into `eligibility_result.computed.low_confidence` (IRA row) and `impact_result.summary.low_confidence`. Without a flag the key is absent.
- The saved result is always the stored-month run. **It never blocks** the run.
- In practice:
  - Q1 and year-only approval dates can flag: January vs March crosses the 1 February cut-off, and January vs any later month changes the full years for the tier.
  - Q2–Q4 cannot.

  Tests: fixtures "assumed month: Q1 date → Low Confidence" and "…Q3 date → no flag".
- The display texts are in IMPACT_ENGINE.md §4.
- Update 1 uses the flag for IRA only; JCA and EU-GPL ignore it.

## U1-10 · Run gate per forecast year

Replaces base §5 run gate "conditional inputs" and the base §4.2 / §9 assumption "a blank year counts as 0".

- **Rule.** For each included US-launched indication, take every year from its own US launch year (approval year if launch is blank; never before Year 1) to the last year. Each such year needs **either**:
  - US revenue for that year; **or**
  - population **and** market share for that year, **plus** the indication's treatment duration **and** the asset's WAC for that year.

  Years before the indication's launch may be blank; they count as 0.
- **A typed 0 is a value; blank (null) is not.**
- Missing years block the whole run, eligibility too, like every other gate item.
- **`422` items**, one per indication that has missing years:
  ```json
  {"missing": [{"input_id": "expected_usa_yoy_revenue_year_1_15", "indication_id": 12, "years": [2036, 2037, 2038, 2039, 2040, 2041, 2042],
                "parts": ["expected_usa_yoy_market_share_year_1_15", "expected_yoy_wac_pricing_opportunity_year_1_15"],
                "reason": "US revenue, or population + market share + treatment duration + WAC, missing"}]}
  ```
  - `years` = the calendar years where neither way is complete.
  - `parts` = the inputs of the second way that are blank in at least one of those years: `size_of_usa_yoy_addressable_population_year_1_15`, `expected_usa_yoy_market_share_year_1_15`, `average_treatment_duration`, `expected_yoy_wac_pricing_opportunity_year_1_15`. WAC is asset-level but is reported inside the indication's item.
  - Inputs page text: "Indication {position}: US revenue 2036–2042 (or market share, WAC)". Consecutive years are shown as a range.
- The catalogue's required / conditional flags (base §7) stay per input. The per-year check lives only in the run gate. The other gate rules (base §5) are unchanged.
- Reference: `missing_years()` in `ira_reference.py`.

## U1-11 · Calculation rules are not eligibility checks

Replaces base §4.5 "one item per rule".

- The eligibility engine builds `checks` from rules with `rule_kind <> 'calculation'` only (IRA: 7 items).
- The impact engine reads IRA-IMP-01.
- `GET /assets/{asset}/eligibility` lists only non-calculation rules.
- Load-time validation (base §4.1) covers IRA-ELIG-07 and IRA-IMP-01 too (types in IMPACT_ENGINE.md §3). Anything wrong → `503`, nothing written (IMPACT_ENGINE.md §10).
- `eligibility_outdated` ignores calculation rules for "rule added" (U1-01). A change to IRA-IMP-01 flags only the impact result.

## U1-12 · One run: eligibility + impact

Replaces base §2 flow, base §4.5 "write the results" and base §5 routes.

- `POST /assets/{asset}/eligibility/run` keeps the same route, access check (`can_edit` on that asset) and gate. Checks in this order: access (`403` / `404`) → rules configuration (U1-26, `503`) → run gate and option values (U1-10, `422`). It then:
  1. reads the inputs once, keeping the read time as `evaluated_at`;
  2. runs the shared IRA calculation;
  3. builds the 4 eligibility results and the IRA impact result;
  4. in **one transaction**, deletes and re-inserts the asset's 4 `eligibility_result` rows and its IRA `impact_result` row for the same `scenario_id`, all with the same `evaluated_at`.
- Response `200`: `{"eligibility": [4 rows as in GET …/eligibility], "impact": [the impact_result row]}`.
- Saved scenarios: the same run with the scenario's inputs and `scenario_id`. The impact screens use the base (`scenario_id` NULL) in Update 1.
- The Impact page re-runs as described in IMPACT_ENGINE.md §5 (client-side, once per page open, editors only).

## U1-13 · Start New Assessment keeps the current assessment

Replaces base §5 lifecycle "Start New Assessment → delete the asset's eligibility_result rows" (base analysis §11.4).

**Route:** `POST /assets/{asset}/assessments`, no body.
- Access: the base run-access rule on that asset **and** the app permission `can_create_assets` (the app's existing "start an assessment" right: Admin, Editor). `403` otherwise; `404` when the asset is not visible.
- Response `201`: `{"assessment_id": 41, "label": "assessed"}`, or `{"assessment_id": null, "label": null}` when there was nothing to keep (the clearing still happens).
- A failing run gate (`missing` only) is **not** an error: the assessment is kept as data only.
- **Errors abort everything** (rollback: nothing kept, nothing cleared), and the route returns the run's error unchanged:
  - `422` with `invalid` items (a stored value that is not a known option, IMPACT_ENGINE.md §10). One `422` body may carry both `missing` and `invalid`; any `invalid` item makes it an error;
  - `503` rules configuration invalid.

  The dialog shows the error and the user stays on the current assessment.

**One transaction:**
1. **Nothing to keep?** If the asset has no `input_value` rows and no indications, go to step 5.
2. **Bring results up to date.** The base results count as **missing** when there is no IRA `impact_result` row for `scenario_id` NULL (this includes assets last run before Update 1) or no eligibility rows. They count as **outdated** when `eligibility_outdated` or `impact_outdated` has a row for the base. If missing or outdated and the run gate passes, run (U1-12) inside this transaction. That run is a normal run: it also writes its own `ran eligibility` audit entry.
3. **Label:**
   - current base results now → `assessed`, `assessed_at` = their `evaluated_at`;
   - otherwise → `data_only`, `assessed_at` NULL, and `eligibility` / `impact` in the snapshot are `[]`. Stale results are **not** kept.
4. **Write the assessment.** Insert one `assessment` row:
   - `kept_by` = the user's id as text (never a name or e-mail);
   - `kept_at` = now, ISO-8601 UTC (SQLite has no default: the app supplies it);
   - `snapshot` as below.

   Then insert one `assessment_document` row per current document of the asset (`replaced_at IS NULL`).
5. **Clear.** Delete the asset's indications, through the app's existing indication delete, which also removes their `input_value` and competitor rows; then the asset-level `input_value` rows; then all its `eligibility_result` and `impact_result` rows (every `scenario_id`). The asset row and its name stay. Documents stay listed on the asset (a kept assessment uses them) and are **not** re-extracted: the new assessment starts with blank inputs, and the user re-runs the extraction when they want it. Stamp `asset.updated_at`. Write the audit entry (U1-15).

**Documents used by a past assessment** (U1-07). The database refuses to delete a document that a past assessment used (trigger on `assessment_document`). This affects two existing app actions:
- **Uploading a file into a slot that already has one** (the app replaces the old document): in one transaction, if the old document is in `assessment_document`, set its `replaced_at` (now, same format as `uploaded_at`) instead of deleting it; otherwise delete it as today. Then insert the new document.
- **Every query that lists or extracts an asset's documents** (Data Submission slots, extraction input, the snapshot's `documents`) adds `AND replaced_at IS NULL`. Replaced rows are only read through past assessments.
- **Deleting a document by hand**, if the app offers it: when the database refuses, show "This document is part of a past assessment and cannot be deleted."
- The app has no asset delete today. If one is added later, it must be a single `DELETE FROM asset`: the foreign keys cascade to everything, and the read-only triggers allow the cascade only once the asset row is gone. Deleting the children first is refused.

**Saved scenarios:** the app has no saved-scenario table yet. If one exists by then, leave the scenarios themselves alone; only their results are deleted (step 5).

**Snapshot** (`schema_version` 1; the database requires the 5 list keys, the others are extra):
```json
{"schema_version": 1,
 "asset": {"asset_id": 7, "name": "TEST-100"},
 "indications": [{"indication_id": 1, "name": "Indication 1", "position": 1, "include": 1}],
 "inputs": [{"input": "payer_mix_medicare", "input_id": 12, "indication_id": 1, "competitor": null,
             "value": 60, "source": "user", "status": "edited", "updated_at": "2026-12-01T09:00:00+00:00"}],
 "documents": [{"document_id": 10, "file_name": "CDP deck.pdf", "types": ["CDP"], "uploaded_at": "2026-11-28T15:00:00+00:00", "extracted_at": "2026-11-28T15:02:00+00:00"}],
 "eligibility": [{"policy_code": "IRA", "scenario_id": null, "status": "in_scope", "tier": null, "in_scope_since": 2036, "reason_tag": null,
                  "checks": [], "computed": {}, "evaluated_at": "2026-12-03T10:00:00+00:00"}],
 "impact": [{"policy_code": "IRA", "status": "calculated", "lifetime_at_risk_usd": 446955093.83, "lifetime_pct": 0.060234,
             "summary": {}, "by_year": [], "rule_versions": {}, "evaluated_at": "2026-12-03T10:00:00+00:00"}],
 "rules": [{"rule_id": "IRA-ELIG-01", "policy_code": "IRA", "step": 1, "rule_name": "…", "rule_kind": "check",
            "pass_text": "…", "fail_text": "…", "params": {}, "version": 1}],
 "policies": [{"policy_code": "IRA", "policy_name": "…", "region": "US", "version_label": "…", "sources": []}]}
```
- `eligibility` / `impact` = the base rows (`scenario_id` NULL), all columns, JSON parsed.
- `rules` = **all** `policy_rule` rows at keep time (all 4 policies, all kinds), also for `data_only`. When results are kept they are current (step 2), so these are exactly the versions they used.
- `documents` = the asset's current documents (`replaced_at IS NULL`): `types` = its `document_file_type` codes, primary first.
- `policies` = all 4 `policy` rows, so the read-only check detail panel can show version labels and sources.
- `inputs` holds every input value of the asset, competitor values included. `input` is the stable text id (`input.id`); `input_id` is the integer, for reference only.
- Values are copied as stored (parsed JSON).
- The read-only pages also need the input labels and options. Take them from the live catalogue by `input`. A catalogue change later only changes labels, never the kept values.

**Reading** (anyone who may open the asset):
- `GET /assets/{asset}/assessments` → `[{"assessment_id", "label", "assessed_at", "kept_at", "kept_by_name"}]`, newest first.
  - `kept_by_name` is the user's current display name, looked up at read time.
  - Deactivated users show their name; a removed user shows "Former user".
- `GET /assets/{asset}/assessments/{id}` → `{"assessment_id", "label", "assessed_at", "kept_at", "kept_by_name", "snapshot"}`.
  - Always filter by **both** `asset_id` and `assessment_id`, so an id belonging to another asset returns `404`.
- There is no update or delete route; the database refuses both anyway.

## U1-14 · Open eligibility decisions (base §9): answered

The client answered all 14 decisions listed in base §9. Everything is built as option A and stays as built, except:

| Base §9 item | Answer | Where |
|---|---|---|
| Quarter dates | As built, plus a Low Confidence flag when the month is assumed | U1-09 |
| WAC Year 1 | One calendar for all series, from the first US launch | U1-08 |
| Indications per region; launch switch-off and "none"; MFN "eligible since" | As built for IRA, JCA and EU-GPL. MFN changes (launch = US plus any MFN reference country) come in Update 2 | Update 2 |

The base §9 assumption "a blank year counts as 0" is replaced by U1-10.

## U1-15 · Audit

Same style as base §5: action, asset id, user id, time; no input values.

| Action | When | Extra fields |
|---|---|---|
| `ran eligibility` (unchanged name) | every run, which now includes the impact result | — |
| `kept assessment` (new) | Start New Assessment | assessment id, label |
| `gave access` (new, 4 ui.md U1-24) | Edit User | the user ids given access |

## U1-25 · Rules are never editable in the app (all policies) *(added 7 Dec 2026)*

Makes explicit what base §3 "Changing a rule later" implied.

- No screen, route, job or import writes `policy` or `policy_rule` (any policy: IRA, MFN, JCA, EU-GPL). The API offers `GET` only for rules (`4 ui.md` U1-27).
- The Rules Engine page is read-only for every role, Admin included.
- A rule or parameter change (e.g. a new IRA-IMP-01 tier ceiling, or the IRA-ELIG-04 threshold for a new year) is a small **admin UPDATE script**, reviewed and run through the release process with the database owner role. The version trigger raises `version`; the views then flag the affected results "Re-assessment needed" / "Re-calculation needed".
- Recommended in the database: the app's runtime role gets `SELECT` only on `policy` and `policy_rule`.

## U1-26 · Option-text matching (all policies) *(added 7 Dec 2026)*

Replaces base §4.1 "Compare exactly".

**Normalise both sides** of every comparison between an input value and an option text in a rule:
1. Unicode NFKC;
2. case-insensitive (casefold);
3. any dash (‐ ‑ ‒ – — ― −) → "-";
4. spaces trimmed, runs of whitespace collapsed to one space.

Examples: a stored "biologic - plasma-derived" matches the excluded modality "Biologic – plasma-derived"; " small  MOLECULE " matches "Small molecule"; a stored "none of the above" matches "None of the above". Reference: `norm()` / `is_in()` in `ira_reference.py`; the two fixtures "text match …".

**Configuration check** (fail closed), at start-up (log it) **and** before every run:
- every option text in the rule parameters below must exist, after normalising, among the `input_option` values of its input;
- no two options of one input may normalise to the same text;
- otherwise refuse every run: `503 {"error": "rules configuration invalid", "rule_id", "key"}`, nothing written. In the run order this comes **before** the run gate and option checks (`422`, U1-10, U1-12).

| Rule | Parameter(s) | Input |
|---|---|---|
| IRA-ELIG-02, MFN-ELIG-03 | `part_a_options`, `part_b_options`, `part_d_options`, `none_options` | `mode_of_administration_medicare_coverage` |
| IRA-ELIG-03, MFN-ELIG-07 | `non_orphan_value` | `fda_orphan_drug_designation` |
| IRA-ELIG-07, MFN-ELIG-06 | `excluded_modalities` | `therapeutic_modality` |
| IRA-ELIG-05 | `small_molecule_value` | `therapeutic_modality` |
| MFN-ELIG-01 | `us_markets`, `eu_markets` | `launch_markets` |
| MFN-ELIG-05 | `excluded_classes` | `therapeutic_class` |
| JCA-SCOPE-01 | `cancer_values` | `indicated_in_the_treatment_of_cancer` |
| JCA-SCOPE-02 | `atmp_modalities` | `therapeutic_modality` |
| JCA-SCOPE-03 | `orphan_values` | `ema_orphan_designation` |

A future rule with an option-list parameter is added to this table in the same script that adds the rule.

**Display:** inputs are shown as the user entered them (e.g. "Excluded: biologic - plasma-derived"); texts built from a rule use the rule's spelling.

## Placeholders added (base §4.5 table)

| Rule | Placeholders |
|---|---|
| IRA-ELIG-07 | `{modality}` |
| IRA-IMP-01 (Impact page) | `{tier}`, `{years}`, `{ceiling}` (percent, e.g. 75), `{factor}` (2 decimals, e.g. 0.60); `$0` texts `{generic_year}`, `{mfp_year}`, `{last_year}` |

## Tests to add to the base §8 list

**Base §8 IRA tests, renumbered** (IRA-ELIG-07 is now step 4): "spend never above the threshold → Not met at step 4" becomes **step 5**; "timeline after the forecast → note" is on **step 5** (IRA-ELIG-04); the generic Not met is **step 7** (was 6). Steps 1–3 are unchanged. Re-check the spend examples against the U1-02 thresholds.

**IRA:**
- plasma-derived → Not met at step 4;
- the threshold table above, and the $320M / $313.1M example;
- Year 1 = first US launch for a later indication, MFN spend included;
- run gate: blank years listed with `parts`; pre-launch blanks and typed 0 accepted;
- Low Confidence: Q1 flags, Q3 does not; a value with `month` null flags;
- IRA-IMP-01 is not in `checks`;
- "None of the above" → IRA Not met at step 2 and MFN Not met at step 3, both with "Excluded: no Medicare Part B or Part D coverage", later steps not evaluated; IRA impact `not_in_scope`;
- an unknown Mode of Administration text → `422 invalid`.

**Option texts and rules (U1-25, U1-26):**
- text matching: the two fixture cases, and a stored "none of the above" (lower case) → Not met at the coverage step;
- configuration: a rule naming an option text missing from the catalogue → `503`, nothing written; two catalogue options that normalise to the same text → `503`; `503` comes before `422`;
- rules read-only: no rule-writing route exists (list the routes); with the runtime role, `UPDATE policy_rule` is refused if you applied the database grant.

**Fixtures:** all 24 cases in `3 impact engine/ira test fixtures.json`, mapped as in IMPACT_ENGINE.md §9.

**Run:** one run writes 4 + 1 rows with the same `evaluated_at`; a not-in-scope impact row lists every IRA rule in `rule_versions` and is not flagged.

**Start New Assessment:**
- assessed / data-only labels, including outdated results with a failing gate;
- a pre-Update-1 asset gets re-run;
- inputs and results cleared, documents kept and not re-extracted;
- a stored invalid option (`422 invalid`) or a broken rule (`503`) → nothing kept, nothing cleared;
- the snapshot opens read-only;
- another asset's id → `404`.

**Documents:** re-uploading into a slot whose document a past assessment used keeps the old row with `replaced_at` and shows only the new one; re-uploading an unused one deletes it as before; deleting a used document by hand shows the message.

**Existing data notice (U1-08):** an asset with a later indication holding series values saved before `UPDATE_1_RELEASED_AT` shows the notice; after those values are re-saved it is gone.
