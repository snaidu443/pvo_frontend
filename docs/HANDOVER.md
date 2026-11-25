# Eligibility page – developer handover

Takeda PVO · 25 Nov 2026 · for the developer building the eligibility page (backend and frontend)

The eligibility page answers one question per policy (**IRA, MFN, JCA, EU-GPL**): *is this asset in scope, and since when?* It is fully rule-based: no AI and no manual review. The rules are agreed with the client and stored as data. The logic is yours to write, one function per rule. The database part is built and tested.

**Read in this order:**
1. this file, for what to build and in what order;
2. `eligibility rules analysis.md`, the full specification. The sections you will use most:
   - §2 end-to-end flow
   - §4 shared calculations
   - §5 decision trees
   - §6 wording
   - §7 database and §7.3 parameters
   - §8 inputs
   - §10 app changes
   - §11 review decisions


## Your to-do list (summary)

Each item links to the detailed section below.

**1. Database** (§3)
- [ ] Copy `eligibility_schema.py` and the three `.sql` files into the app's `eligibility/` folder.
- [ ] Apply `init_db.py eligibility.patch` to `db/init_db.py`.
- [ ] Run `python db/init_db.py --seed-demo` (creates the tables), then `python db/init_db.py --seed-eligibility` **once** (loads the 20 rules).
- [ ] Run `python test_eligibility_schema.py` (SQLite) and `test_eligibility_postgres.sql` (Lakebase); both must pass.
- [ ] Switch SQLite foreign keys on for every connection (`PRAGMA foreign_keys = ON`).

**2. Eligibility engine** (§4; logic in the analysis §4–§5)
- [ ] One function per rule ID (20), reading its parameters from `policy_rule.params`. Refuse to run if a parameter is missing or the wrong type.
- [ ] Read `input_value` for included indications in one transaction, and keep the read time as `evaluated_at`.
- [ ] Work out the launch category first (global / US only / EU only / none) and switch policies off.
- [ ] IRA and MFN use US-launched indications; JCA and EU-GPL use EU-launched ones.
- [ ] Shared calculations: Medicare spend by calendar year, IRA threshold (+2.63%/yr), IRA timeline, generic year, JCA order.
- [ ] Write 4 `eligibility_result` rows per asset in one transaction, replacing the previous run. `checks` has one item per rule (per indication for JCA), with `rule_version` and the filled `display_text`.

**3. API** (§5)
- [ ] `POST /assets/{asset}/eligibility/run` and `GET /assets/{asset}/eligibility` (results + policies + rules + "re-assessment needed" reason).
- [ ] Access check on every call. To run: `can_edit` for the user's role **on that asset**.
- [ ] Run gate: required inputs per indication by region; an unresolved conflict counts as missing.
- [ ] Start New Assessment deletes the results; the Impact page re-runs eligibility first if flagged; saved scenarios store their own results (`scenario_id`).
- [ ] Write "ran eligibility" to `audit_log`.

**4. Frontend** (§6)
- [ ] Chip per policy: "Inclusion – eligible since {year}" (EU-GPL: partially / fully), or "Not in scope" plus the reason tag.
- [ ] Numbered steps: Inclusion Trigger / Policy Exclusion / Not evaluated, with their texts. JCA has an indication selector and labels its steps Triggers / Not triggered.
- [ ] Check detail panel (inputs used and source, rule ID, policy sources), the IRA timeline (MFP eligibility / MFP application), and a "Re-assessment needed" banner with Re-run.
- [ ] Remove the old "Pending / human review" wording.

**5. Elsewhere in the app** (§7)
- [ ] Mode of Administration option "Inpatient (Medicare **Part A**)", including in the CDP extraction spec.
- [ ] "Not pursuing" option on EU MAA Submission and EU EMA Approval timing.
- [ ] Input catalogue:
  - [ ] conditional rules for treatment duration and US population;
  - [ ] JCA tag on EU MAA Submission Timing;
  - [ ] all four policy tags on Launch Markets.
- [ ] Re-extraction keeps indication IDs and user-edited values; quarter-only dates are stored as the first month of the quarter.
- [ ] Stamp `asset.updated_at` when indications change or a value is cleared.

**6. Tests** (§8)
- [ ] Engine unit tests from the decision trees (cases listed in §8).

**7. Open** (§9)
- [ ] 14 eligibility decisions are awaiting the client (`reference/…Pending Confirmations.xlsx`, sheet "Eligibility confirmations"). Build them as option A; most answers would only mean changing a parameter or one rule function.

---

## 1. What is in this folder

| File | Use |
|---|---|
| `HANDOVER.md` | This file |
| `eligibility rules analysis.md` | Full specification and decision history |
| `eligibility_schema.py` | Module for `db/init_db.py`: `ensure_schema(conn, postgres=…)` creates the tables; `seed(conn, postgres=…)` loads the base data once |
| `eligibility schema postgres.sql` | Tables, trigger and view for **PostgreSQL / Databricks Lakebase** (production) |
| `eligibility schema sqlite.sql` | The same for **SQLite** (local development) |
| `eligibility seed data.sql` | Base data: 4 policies, 20 rules, 41 parameters, on-screen texts, source links. One file for both databases |
| `init_db.py eligibility.patch` | The change to the app's `db/init_db.py` (18 added lines) |
| `eligibility_rules.sqlite` | Ready-made SQLite file with `policy` and `policy_rule` loaded. Open it in any SQLite browser to see the rules. The app does not use it |
| `test_eligibility_schema.py` | SQLite tests: `python test_eligibility_schema.py` → `ALL OK` |
| `test_eligibility_postgres.sql` | PostgreSQL tests (everything rolled back): `psql -v ON_ERROR_STOP=1 -f test_eligibility_postgres.sql` |
| `reference/Takeda PVO – Eligibility Open Questions v01.xlsx` | The client's answers that the rules are based on |
| `reference/Demo UI v11 – Pending Confirmations.xlsx` | Decisions still awaiting the client. Eligibility ones are on the sheet **"Eligibility confirmations"** (§9 below) |

---

## 2. How it fits together

```
Inputs page ── "Confirm & run" ──►  API: POST run eligibility
                                     │ 1. access + run gate (required inputs per indication)
                                     │ 2. engine: load rules + params from DB, read input_value,
                                     │    shared calculations, 4 policy trees
                                     │ 3. write 4 rows to eligibility_result (one transaction)
                                     ▼
Eligibility page ◄── API: GET results (+ eligibility_outdated flag)
Impact page      ◄── same results (re-run first if flagged)
```

| Piece | Where | Who changes it |
|---|---|---|
| Policies (4): name, region, version label, source links | table `policy` | base data once; later small UPDATE scripts |
| Rules (20): rule ID, step, kind, on-screen texts, **parameters** | table `policy_rule` (`params` is JSON) | same; a trigger raises `version` on every real change |
| Rule logic | **your code**, one function per `rule_id` | you |
| Results | table `eligibility_result` (4 rows per asset, plus 4 per saved scenario) | the engine |
| "Re-assessment needed" | view `eligibility_outdated` | nobody: it is calculated on every query |

Database files are SQLite for local development and PostgreSQL (Lakebase) in production. They define the same 3 tables, 1 view and 1 trigger.

---

## 3. Step 1 – Database

1. Copy `eligibility_schema.py`, `eligibility schema postgres.sql`, `eligibility schema sqlite.sql` and `eligibility seed data.sql` into a new folder **`eligibility/`** at the app's root (next to `users/`).
2. Apply `init_db.py eligibility.patch` to `db/init_db.py` (`git apply "init_db.py eligibility.patch"`, or by hand). It:
   - adds `eligibility/` to the import path;
   - calls `eligibility_schema.ensure_schema(...)` in `Store.__init__`, after the asset, input and user tables;
   - appends the eligibility tables to `--schema`, **as written**. They must not go through `backend.translate_ddl`: the JSON checks, trigger and view are written separately for each database;
   - adds the flag `--seed-eligibility`.
3. Run as usual: `python db/init_db.py --seed-demo` creates the eligibility tables too (safe on every start).
4. Load the rules **once**: `python db/init_db.py --seed-eligibility`. It prints `eligibility rules: 20 inserted`. Running it again prints `already loaded, nothing changed`.
   - `--fresh` deletes the local SQLite file: run `--seed-eligibility` again after it.
   - On Lakebase: `python db/init_db.py --databricks --seed-eligibility`.
5. Check: `python test_eligibility_schema.py` (from the eligibility folder) prints `ALL OK`. On Lakebase or PostgreSQL, run `test_eligibility_postgres.sql` after the schema and seed. It needs the app's `asset`, `input` and `input_value` tables, and every line must start with `ok`.

Notes:
- **SQLite foreign keys are off by default.** Every app connection must run `PRAGMA foreign_keys = ON`, or the cascade from `asset` to `eligibility_result` won't happen.
- **Changing a rule later:** write a small UPDATE script, e.g. add a newly published IRA threshold:
  `UPDATE policy_rule SET params = json_set(params, '$.threshold_usd."2028"', 217695265) WHERE rule_id = 'IRA-ELIG-04';`
  (PostgreSQL: `jsonb_set(params, '{threshold_usd,2028}', '217695265')`). The trigger raises the rule's `version`, and every assessed asset then shows "Re-assessment needed".
- **No secrets in these files.** The Lakebase connection comes from the app's existing `.env` settings.

### Tables (23 columns)

| Table | Columns |
|---|---|
| `policy` | `policy_code` (PK: IRA, MFN, JCA, EU-GPL) · `policy_name` · `region` (US/EU) · `version_label` · `sources` (JSON `[{title,url}]`, https only) |
| `policy_rule` | `rule_id` (PK, e.g. `IRA-ELIG-01`) · `policy_code` · `step` (unique per policy) · `rule_name` · `rule_kind` (`check` / `information` / `trigger` / `window`) · `pass_text` · `fail_text` · `params` (JSON object) · `version` |
| `eligibility_result` | `asset_id` · `scenario_id` (NULL = the asset's real inputs; else a saved scenario) · `policy_code` (unique together) · `status` (`in_scope` / `not_in_scope`) · `tier` (EU-GPL `partial` / `full`) · `in_scope_since` · `reason_tag` · `checks` (JSON list) · `computed` (JSON object) · `evaluated_at` |
| `eligibility_outdated` (view) | `asset_id` · `scenario_id` · `reason`: rule changed / rule removed / rule added / inputs changed / asset changed |

---

## 4. Step 2 – The engine

### 4.1 Load and validate the rules
- Read `policy` and `policy_rule` (with `params` parsed as JSON).
- For each rule, check that every parameter key its function needs is present and has the right type. **If anything is wrong, refuse to run** with a configuration error; never use a default. Keys, types, values and meanings are in analysis **§7.3**.
  - number: `0.0263`
  - text: `"No"`
  - year-month: `"2028-01"`
  - list of option texts: `["Yes", "Uncertain"]`
  - by year: `{"2026": 206680891}`
- Option texts in `params` match the app's `input_option` values **exactly** (e.g. `"Cell & gene therapy"` with a capital C, and `"Inpatient (Medicare Part A)"`). Compare exactly.

### 4.2 Read the inputs
- Read `input_value` for the asset and the 20 inputs in analysis **§8**: `launch_markets`, `payer_mix_medicare`, `mode_of_administration_medicare_coverage`, `fda_orphan_drug_designation`, the US revenue inputs, `us_launch_timing`, `us_fda_approval_timing`, `usa_patent_expiry_date`, `usa_end_of_regulatory_exclusivity_period`, `therapeutic_modality`, `therapeutic_class`, `indicated_in_the_treatment_of_cancer`, `eu_maa_submission_timing`, `ema_orphan_designation`, `eu_ema_approval_timing`, `eu_launch_timing`.
- Use only indications with `include = 1`.
- **Value shapes** (from the app's `input_value.value`):

  | Kind | Shape |
  |---|---|
  | `select` | the option text |
  | `multi_select` | a list |
  | `percent` | 0–100 |
  | `year` | integer |
  | `year_month` | `{"year", "month"}`; month may be null → treat as January |
  | `series` | 15 values for Years 1–15; null → 0 |

- **Read all inputs in one transaction and record the time you read them.** That time becomes `evaluated_at` (not the save time). Otherwise an edit made during the run would never be flagged.

### 4.3 Shared calculations (analysis §4)
- **Launch category** (from Launch Markets across included indications):
  - US = `US`; EU = Germany, France, Spain, Italy, Other EU markets (lists in `MFN-ELIG-01.params`). **UK and Japan count as neither.**
  - global = US and an EU country · US only = US, no EU · EU only = EU, no US · **none** = neither.
- **Which indications each policy uses:** IRA and MFN only those launched in the **US**; JCA and EU-GPL only those launched in an **EU** country (and not "Not pursuing" an EU MAA).
- **Revenue on the calendar:**
  - each indication's revenue Year 1 = its US Launch Timing year, or its US FDA Approval year if launch is blank;
  - the asset-level WAC series starts at the asset's first US launch year.
- **US revenue (indication, year):** the entered revenue; if blank, (min(duration, 12) ÷ 12) × WAC × population × market share % ÷ 100.
- **Medicare spend (year)** = Σ over US-launched indications of revenue × Payer Mix % ÷ 100.
- **IRA threshold(Y):** `threshold_usd[Y]` if present; otherwise the latest published value × (1 + `threshold_growth_rate`)^(Y − that year). Today: 2026 $206,680,891 → 2030 $229,296,614 → 2038 $282,222,914.
- **IRA timeline year T:**
  1. take the earliest US FDA approval among non-orphan, US-launched indications;
  2. add 84 months (Small molecule) or 132 months (all others);
  3. if the resulting month is ≤ February, T = that year, else the next year.
- **Generic year G** = max(USA Patent Expiry Date, first US FDA approval year + exclusivity years **rounded up**).
- **JCA indication order:** EU EMA approval year, then EU MAA year-month, then `indication.position`.

### 4.4 The four policy trees (analysis §5: follow it exactly)
- **Launch category first:**
  - US only → JCA and EU-GPL Not in scope, tag `US-only launch`;
  - EU only → IRA and MFN Not in scope, tag `EU-only launch`;
  - none → all four Not in scope, tag `No US or EU launch`.
  - In each case the policy's checks are all `not_evaluated`.
- **IRA (6 steps, all must pass, in order):**
  1. Medicare population: Payer Mix > 0 in any US indication.
  2. Coverage: inpatient (Part A) → Not met.
  3. Non-orphan indication.
  4. Spend: the earliest selection year S ≥ T with spend(S−1) > threshold(S). If T is after the last forecast year + 1 → Not met with `note_outside_forecast`.
  5. Timeline: information step, always Pass.
  6. Generic: G ≤ S → Not met.

  In scope since S.
- **MFN (7 steps, all must pass, in order):**
  1. Launch category = global.
  2. Medicare population.
  3. Coverage: inpatient (Part A) → Not met; Part B → GLOBE, Part D → GUARD.
  4. Spend > $100M (GLOBE) or $69M (GUARD) in any year.
  5. Class ≠ "None of the following" ("Unknown" passes).
  6. Not plasma-derived or cell & gene therapy.
  7. Non-orphan.

  In scope since = latest of (first year spend > threshold, first non-orphan FDA approval year, first EU launch year, or EU EMA approval year if launch is blank).
- **JCA (per indication; any of 5 triggers):**
  1. cancer = Yes/Uncertain and MAA ≥ 2025-01;
  2. modality = Cell & gene therapy;
  3. EMA orphan/breakthrough and MAA ≥ 2028-01;
  4. MAA ≥ 2030-01;
  5. an earlier indication is in scope.

  The asset is in scope if any indication is; since = MAA year of the first in-scope indication.
- **EU-GPL:** M = earliest EU MAA among EU indications.
  - none → Not in scope ("no EU MAA planned");
  - M < 2026-12 → Not in scope (`note_before_window`);
  - 2026-12 ≤ M ≤ 2028-12 → **partial** (step 01 pass, step 02 not evaluated);
  - M ≥ 2029-01 → **full** (step 01 not evaluated, step 02 pass).

  Since = year of M.
- **"Uncertain" / "Unknown":** treated conservatively, as above; show the notes in `params` (`note_uncertain`, `note_unknown`).

### 4.5 Write the results
- Delete and insert the asset's 4 rows (same `scenario_id`) **in one transaction**.
- `checks`: one item per rule, in step order, **including `not_evaluated` ones**. For JCA, one item per rule per indication. Example:
  ```json
  {"rule_id": "IRA-ELIG-04", "rule_version": 1, "state": "pass",
   "display_text": "Medicare spend $310M in 2040 is above the $305.1M threshold",
   "inputs_used": [{"input_id": "payer_mix_medicare", "indication_id": 12, "value": 60, "source": "user", "status": "edited"}]}
  ```
  - `state`: `pass` / `not_met` / `not_evaluated`. `display_text` only when evaluated, built from `pass_text` / `fail_text` by filling the placeholders.
  - JCA items also carry `indication_id`.
- `computed`: whatever the page and the Impact page need, e.g. `{"launch_category": "global", "selection_year": 2041, "mfp_application_year": 2043, "timeline_year": 2037, "spend_by_year": {...}, "model": "GUARD", "indications": [{"indication_id": 12, "status": "in_scope", "in_scope_since": 2029}]}`.
- **Placeholders to fill** (from the seeded texts):

  | Rule | Placeholders |
  |---|---|
  | IRA-ELIG-02 | `{part_label}` |
  | IRA-ELIG-03, MFN-ELIG-07, JCA-SCOPE-05 | `{n}` (indication number) |
  | IRA-ELIG-04 | `{spend}`, `{spend_year}`, `{threshold}` |
  | MFN-ELIG-04 | `{spend}`, `{spend_year}`, `{threshold}`, `{part}` |
  | IRA-ELIG-05 | `{selection_year}`, `{mfp_application_year}` |
  | IRA-ELIG-06 | `{generic_year}`, `{selection_year}` |
  | MFN-ELIG-01 | `{category}` (US / EU) |
  | MFN-ELIG-03 | `{part}`, `{model}` |
  | MFN-ELIG-05 | `{class}` |
  | MFN-ELIG-06 | `{modality}` |
  | JCA-SCOPE-03 | `{maa_year}` |
  | JCA-SCOPE-04 | `{maa_from_year}` |
  | GPL-ELIG-01/02 | `{maa_month}` (e.g. "Mar 2028") |

  Money is shown in $M.

---

## 5. Step 3 – API

Suggested routes, following the app's `/assets/{asset}` style:

| Route | Does |
|---|---|
| `POST /assets/{asset}/eligibility/run` | Access check → run gate → engine → `200` with the results. `422` with `{"missing": [{"input_id", "indication_id", "reason"}]}` when the run gate fails |
| `GET /assets/{asset}/eligibility` | The 4 results, `policy` rows (name, version label, sources), `policy_rule` rows (ID, step, name, kind), and the outdated reasons |
| (saved scenarios) | Same engine with the scenario's inputs; write the rows with that `scenario_id` |

- **Access (every route):** the user may open the asset (admins: every asset; others: a `user_asset` row). **To run**, the user's role on **that asset** (`user_asset.role_code`) must have `can_edit`. Admin, Editor and Collaborator can run; viewers can't. Never return another asset's rows: the view and tables list all assets.
- **Run gate**, blocking the whole run (E-24):
  - required inputs missing, **per indication by region**: an indication's US inputs only if it launches in the US, its EU inputs only if it launches in an EU country. "Indicated in the Treatment of Cancer" counts as EU. Japan inputs never block;
  - conditional inputs: US revenue, **or** population + market share + treatment duration;
  - any input still holding a **conflict** (a JSON list from the extraction) counts as missing until the user picks a value;
  - no included indication, or an indication with no Launch Markets.
- **"Confirm & run"** accepts all values, AI-extracted ones included, whatever their confidence.
- **Re-assessment flag:** `SELECT reason FROM eligibility_outdated WHERE asset_id = :id AND scenario_id IS NULL`. Show the reason. It clears itself after a re-run.
- **Lifecycle:**
  - Start New Assessment → delete the asset's `eligibility_result` rows.
  - Opening the Impact page while flagged → re-run eligibility first, automatically.
  - Unsaved scenarios → calculate only, never store.
- **Audit:** write `ran eligibility` to `audit_log` (no values).

---

## 6. Step 4 – Frontend (eligibility page)

- **One card per policy**, in the order IRA, MFN, JCA, EU-GPL:
  - **Chip:** `Inclusion – eligible since {year}`. EU-GPL: `Inclusion – partially eligible since {year}` / `Inclusion – fully eligible since {year}`. Otherwise `Not in scope`, plus the reason tag when switched off by launch.
  - **Numbered steps**, labelled **Inclusion Trigger** (pass) / **Policy Exclusion** (not met) / **Not evaluated**, with `display_text` under each.
  - **JCA:** an indication selector; steps labelled **Triggers** / **Not triggered**; the chip names the first in-scope indication.
  - **IRA:** the timeline step shows "MFP eligibility Feb {S} · MFP application Jan {S+2}".
- **Check detail panel:** the input values used (from `inputs_used`) with source and status; rule ID; policy version label; the policy's source links. Offer "Edit in Inputs".
- **Banner** when flagged: "Re-assessment needed – {reason}", with a Re-run button.
- **Not yet assessed** state when there are no results.
- Remove the demo's "Pending / human review" wording.

---

## 7. Step 5 – Changes elsewhere in the app (analysis §10, §11)

- Mode of Administration option **"Inpatient (Medicare Part A)"**: the catalogue already has it; **the CDP extraction spec still says Part B**, so fix it and update existing values.
- **"Not pursuing"** option on EU MAA Submission Timing and EU EMA Approval Timing.
- **Input catalogue:**
  - conditional rules for Average Treatment Duration and US Addressable Population ("required when US revenue is not entered");
  - JCA tag on EU MAA Submission Timing; all four policy tags on Launch Markets;
  - the required-input logic (`inputs.CONDITIONS` / coverage) made per indication by region.
- **Extraction:**
  - keep indication IDs stable on re-extraction (update in place; never delete and recreate);
  - keep user-entered and edited values, showing the new AI value as a suggestion;
  - store quarter-only dates as the first month of the quarter.
- **Stamp `asset.updated_at`** whenever indications are added, renamed, ticked or unticked, or a value is cleared.
- The `db` README (16 Nov) is out of date: roles, input count, and the Part B option.

---

## 8. Testing checklist

**Engine unit tests (from the decision trees; build them as fixtures):**
- **Launch:** Japan-only → all Not in scope ("No US or EU launch"); US + UK only → US only (JCA and EU-GPL off).
- **IRA:**
  - Payer Mix 0 → Not met at step 1; inpatient → Not met at step 2; all US indications orphan → Not met at step 3.
  - Spend never above the threshold → Not met at step 4; timeline after the forecast → note.
  - Pass case: small molecule, approved Jan 2030 (T = 2037), spend first above the threshold in 2040 → S = 2041, MFP application 2043. Generic 2041 → Not met; 2042 → Pass.
  - Approval in Feb 2030 → T = 2037; Mar 2030 → T = 2038.
- **MFN:** US-only → Not met at 1; inpatient → Not met at 3; Part D spend $70M → Pass at 4 (> $69M); class "None of the following" → Not met; "Unknown" → Pass; Cell & gene therapy → Not met at 6.
- **JCA:** "Uncertain" cancer → trigger with note; MAA Dec 2027 orphan → no trigger, Jan 2028 → trigger; a later indication via trigger 05; a "Not pursuing" indication skipped.
- **EU-GPL:** no MAA; Nov 2026 (before the window); Dec 2026 and Dec 2028 (partial); Jan 2029 (full).
- **Results:** every rule has a check item (including Not evaluated); `evaluated_at` = read time; a run replaces exactly 4 rows.

**Database:** `python test_eligibility_schema.py` and `test_eligibility_postgres.sql` (already passing on SQLite 3.50 and PostgreSQL 16).

To keep the folder clean when running the Python test, use `PYTHONDONTWRITEBYTECODE=1`.

---

## 9. Still open – build as currently designed

- **Waiting on the client:** 14 decisions in `reference/Demo UI v11 – Pending Confirmations.xlsx`, sheet **"Eligibility confirmations"**. All are built as **option A**:
  1. indications per region;
  2. required inputs per indication;
  3. launch switch-off and "none";
  4. inpatient also out of MFN;
  5. Uncertain / Unknown;
  6. no Pending status;
  7. conflicts block the run;
  8. "Confirm & run" accepts all values;
  9. quarter dates;
  10. generic vs "eligible since" year;
  11. MFN "eligible since" year;
  12. first EU MAA;
  13. WAC Year 1;
  14. who can run.

  Most answers would only mean changing a parameter or one rule function.
- **Assumptions:**
  - a blank year in a 15-year series counts as 0;
  - EU-GPL step states per tier (§4.4).
- **Rule IDs and version labels** (e.g. `IRA CMS v3.2`) are placeholders agreed with the client.
- **Production check:** apply the patch on a copy of the Lakebase database first and run `test_eligibility_postgres.sql` there.

All of this material is generated or reviewed by an assistant. Have a person review the code you build from it, and run the usual static analysis, dependency scanning and access-control tests before production.
