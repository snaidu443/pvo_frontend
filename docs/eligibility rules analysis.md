# Takeda PVO – Eligibility page: how it works, rules, data and decisions

Version 3.4 · 25 Nov 2026 (3.4: fitted to the app's init_db.py, E1–E5; 14 decisions sent for client confirmation (own sheet) · 3.3: review decisions R2–R24 applied; results per saved scenario · 3.2: re-assessment view extended; adversarial review §11 · 3.1: checked against the app database) · **Status: rules agreed with the client (answers 19 Nov, Q-05 updated 20 Nov), aligned with Demo UI v11 and Input Fields 20261120; database files tested on PostgreSQL 16 and SQLite.** The decision history is in Appendix A.

## 0. Files in this folder

Start with **`HANDOVER.md`** (what to build, in order). This document is the full specification.

| File | What it is | How to use |
|---|---|---|
| `HANDOVER.md` | Developer handover: what to build, in order, with checklists | Read first |
| `eligibility rules analysis.md` | This document: the full specification and the decision history | Reference |
| `eligibility schema postgres.sql` | Table definitions, **PostgreSQL / Lakebase (production)** | Created by `init_db.py` through `eligibility_schema.py`; safe to re-run |
| `eligibility schema sqlite.sql` | The same tables for **SQLite (local development)** | As above |
| `eligibility seed data.sql` | **Base data**: 4 policies, 20 rules, 41 parameters, texts, source links. Works on both databases | Load **once**: `python db/init_db.py --seed-eligibility` (or run by hand; a second run fails and changes nothing) |
| `eligibility_rules.sqlite` | A ready SQLite file with `policy` and `policy_rule` loaded (and the version trigger) | Open to browse the rules; not used by the app |
| `eligibility_schema.py` | Module for the app's `db/init_db.py`: `ensure_schema()` and `seed()` | Copy with the three .sql files into the app's `eligibility/` folder |
| `init_db.py eligibility.patch` | The change to the app's `db/init_db.py`: calls the module, adds `--seed-eligibility` | Review and apply |
| `test_eligibility_schema.py` | SQLite tests (in memory) | `python test_eligibility_schema.py` → `ALL OK` |
| `test_eligibility_postgres.sql` | PostgreSQL tests (rolled back) | `psql -v ON_ERROR_STOP=1 -f test_eligibility_postgres.sql` |
| `reference/Takeda PVO – Eligibility Open Questions v01.xlsx` | The client's answers to the eligibility questions (19 Nov; Q-05 changed 20 Nov) | Evidence for the rules |
| `reference/Demo UI v11 – Pending Confirmations.xlsx` | Decisions still awaiting the client; eligibility ones on the sheet "Eligibility confirmations" | Build as currently designed (option A) |

Source documents (in the project's `docs/` folder, not included):
- `docs/Takeda PVO Requirements - Asset Impact Analysis v01.xlsx` (sheet *2. Eligibility*);
- `docs/Input Fields 20261120_TD Comments.xlsm` (current input list);
- `docs/All_Global Policy Framework Considerations and Scenarios_20261109.xlsx`;
- `docs/Takeda Global Policy Value Optimizer – Demo UI v11.html` (current demo);
- `applicaiton db/current_application_db_readme.md` (app database).

When they disagree, the client's answers win, then the input workbook, then the framework.

---

## 1. Summary

The eligibility page answers one question per policy: **is this asset in scope, and since when?** It is fully **rule-based and automatic**. There is no AI and no manual review: every check ends as *Inclusion Trigger*, *Policy Exclusion* or *Not evaluated*.

| Policy | Assessed per | How checks combine | Result | "Eligible since" |
|---|---|---|---|---|
| **IRA** – Medicare price negotiation | asset | all 6 checks must pass, in order; the first Policy Exclusion stops the rest | Inclusion / Not in scope | the selection year (first year the asset can be selected for negotiation) |
| **MFN** – Most Favored Nation pricing | asset | all 7 checks must pass, in order; the first Policy Exclusion stops the rest | Inclusion / Not in scope | latest of: first year spend > threshold, first non-orphan FDA approval year, first EU launch year |
| **JCA** – EU Joint Clinical Assessment | each indication | any 1 of 5 triggers puts an indication in scope; the asset is in scope if any indication is | Inclusion / Not in scope (+ which indications) | EU MAA submission year of the first in-scope indication |
| **EU-GPL** – EU General Pharmaceutical Legislation | asset | 2 date windows on the asset's first EU MAA | Partially / Fully eligible / Not in scope | year of the first EU MAA submission |

Before any policy runs, the **launch category** can switch policies off: "US only" → JCA and EU-GPL *Not in scope*; "EU only" → IRA and MFN *Not in scope*; **"none"** (no US and no EU launch, e.g. Japan or UK only) → all four *Not in scope*. The category comes from Launch Markets, a multi-select of countries per indication (§4). **IRA and MFN look only at indications launched in the US; JCA and EU-GPL only at indications launched in an EU country** (R7).

---

## 2. How the page works end to end

```mermaid
flowchart TD
    A[Inputs page: tabs Clinical, Regulatory, Access,<br/>Forecast, Competitors. Confirm and run on the last tab] --> B{All required inputs present?<br/>US inputs only if the US is launched,<br/>EU inputs only if the EU is launched}
    B -- no --> B1[Blocked: list the missing inputs.<br/>Eligibility cannot run E-24]
    B -- yes --> C[Engine reads policies, rules and params<br/>from the database and checks every rule's params]
    C -- invalid --> C1[Refuse to run: configuration error]
    C -- valid --> D[Read the asset's input values<br/>included indications only]
    D --> E[Shared calculations: launch category,<br/>Medicare spend per year, IRA timeline year,<br/>generic entry year, JCA indication order]
    E --> F[Launch category switch-off]
    F --> G1[IRA tree]
    F --> G2[MFN tree]
    F --> G3[JCA tree]
    F --> G4[EU-GPL tree]
    G1 & G2 & G3 & G4 --> H[Write 4 result rows in one transaction,<br/>replacing the previous run]
    H --> I[Eligibility page: chips, steps, texts, evidence]
    I --> J[Impact page and dashboard read the same results]
    K[A rule is changed with an UPDATE script:<br/>trigger raises the rule version] --> L[eligibility_outdated lists the asset:<br/>re-assessment needed C-11]
    L -.-> A
```

1. **Inputs.** The user reviews inputs on the Inputs page: tabs Clinical, Regulatory, Access and Forecast, then Competitors last, which has "Confirm & run" (Demo UI v11). Values are in the app's `input_value` table (AI-extracted, entered or edited).
2. **Run gate.** If a required input is missing, the whole tool is blocked and the page lists what is missing (E-24). Required means:
   - required in the input catalogue;
   - conditional inputs when their condition applies (US revenue, or population + market share + treatment duration);
   - US inputs only when the US is launched, and EU inputs only when the EU is launched. "Indicated in the Treatment of Cancer" counts as an EU input for this, because only JCA uses it.
   - Japan inputs are captured but never block eligibility.
   - **Per indication** (R8): an indication's US inputs are required only if that indication launches in the US, and its EU inputs only if it launches in an EU country.
   - A value that still holds an **unresolved conflict** (two values from the documents) counts as missing until the user chooses one (R3).
   - "Confirm & run" accepts all values, AI-extracted ones included, whatever their confidence (R4).
3. **Rules.** The engine reads `policy` and `policy_rule`, and checks each rule's `params` (every key present, right type). If anything is wrong it **refuses to run**; it never evaluates a rule with guessed values.
4. **Inputs read.** For the asset, only indications with `include = 1`. IRA and MFN use the indications launched in the US; JCA and EU-GPL use those launched in an EU country (R7).
5. **Shared calculations** (§4): launch category, yearly Medicare spend, IRA timeline year, generic entry year, JCA indication order.
6. **Switch-off and the four trees** (§5). Each produces a status, a tier (EU-GPL), an "eligible since" year, a reason tag, and one outcome per check with its on-screen text.
7. **Save.** One `eligibility_result` row per policy (4 per asset), written in one transaction. A new run replaces the previous rows.
8. **Show.** The page shows:
   - a chip per policy ("Inclusion – eligible since 2041", or "Not in scope");
   - the numbered steps, labelled Inclusion Trigger / Policy Exclusion / Not evaluated, with their texts;
   - a JCA indication selector;
   - a detail panel per check with the input values used and their source, the rule ID and the policy source links.
9. **Re-assessment.** `eligibility_outdated` is a view: it is worked out on every query, never stored or updated. It lists an asset when:
   - a rule it used changed (the trigger raised the version), was removed, or a rule was added;
   - any of its input values, or the asset row, changed after the run.

   The API reads it (filtered to assets the user may open) to show "Re-assessment needed" with the reason. Results stay unchanged until someone re-runs; a re-run clears the flag (C-11).
10. **Who and when** (R20–R24):
    - Anyone who can edit the asset's inputs can run eligibility: Admin, Editor and Collaborator (R24).
    - Opening the **Impact page** while the results are flagged **re-runs eligibility automatically** first (R22).
    - **Start New Assessment** deletes the asset's eligibility results; the page shows "Not yet assessed" (R20).
    - **Scenarios:** unsaved what-if scenarios are calculated on the fly and never stored. A **saved** scenario stores its own 4 result rows (`scenario_id`), which are flagged for re-assessment by the same rules (R21).

---

## 3. What is in code and what is in data

| Item | Code or data | Where |
|---|---|---|
| The logic of each check (the trees in §5) | **Code**, one function per `rule_id` | eligibility engine (to be built) |
| How checks combine per policy, the switch-off, "eligible since" | **Code** | engine |
| Shared calculations: launch category, spend, Year 1 anchor, threshold growth, timeline, generic year, indication order | **Code**, using parameters from data | engine |
| Run gate (missing required inputs) | **Code**, using the input catalogue | app (run endpoint) |
| Checks on everything read from the database (§7.2) | **Code**, fail closed | engine |
| Policy chip texts and step labels ("Inclusion – eligible since …", "Not in scope", "Inclusion Trigger", "Policy Exclusion", "Not evaluated") | **UI code** (Demo UI v11 wording) | eligibility page |
| Policy order on the page (IRA, MFN, JCA, EU-GPL) | **UI code** | eligibility page |
| Policy names, regions, version labels, source links | **Data** | `policy` |
| Rule IDs, steps, names, kinds | **Data** | `policy_rule` |
| All thresholds, dates, month counts, country and option lists, notes (41 parameter keys) | **Data** | `policy_rule.params` |
| On-screen text per check (Pass / Not met) | **Data** | `policy_rule.pass_text`, `fail_text` |
| Rule versions | **Data**, raised by a database trigger on any content change | `policy_rule.version` |
| Re-assessment flag | **Database view** | `eligibility_outdated` |
| Results of each run | **Data** | `eligibility_result` |
| Base data | **Loaded once, manually** | `eligibility seed data.sql` |
| Later rule changes (Phase 1) | Small UPDATE scripts run by developers; no Admin screen. Phase 2 adds Admin editing with approve/publish | – |
| What each check does in words, parameter meanings, requirement references, framework wording | **Documentation** (this document, §5 and §7.3) | – |

---

## 4. Shared calculations

**Indications used:** only those with `include = 1`. **IRA and MFN** use only indications whose Launch Markets include the US. **JCA and EU-GPL** use only indications launched in an EU country, and skip those whose EU MAA is "Not pursuing" (R7).

**Launch category** (Demo UI v11), from Launch Markets (multi-select per indication) across included indications:
- **global** if any indication launches in the US and any launches in an EU country;
- **US only** if the US but no EU country;
- **EU only** if no indication launches in the US but at least one launches in an EU country;
- **none** if no indication launches in the US or an EU country (e.g. Japan or UK only) → all four policies Not in scope, tag "No US or EU launch" (R9).

US = `us_markets` (US). EU = `eu_markets` (Germany, France, Spain, Italy, Other EU markets). **UK and Japan count as neither.** The lists are parameters of MFN-ELIG-01; the switch-off uses the same lists.

**Revenue on the calendar (Year 1 anchor).** The app stores "(Year 1-15)" inputs as 15 values and does not read the Forecast file yet. Until a forecast gives calendar years (client Q-01a), each indication's **Year 1 = its US Launch Timing year**, or its **US FDA Approval Timing year** if launch is blank.

**WAC series (asset level).** Year 1 of "Expected YoY WAC Pricing Opportunity" = the asset's **first US launch year**, the earliest Year 1 among the US-launched indications (R13). Example: Indication 1 launches in 2029 and Indication 2 in 2032, so Indication 2's 2032 revenue uses WAC Year 4.

**US revenue per indication and year:**
- Expected USA YoY Revenue, if entered (it wins);
- otherwise (min(Average Treatment Duration, 12) ÷ 12) × WAC × Addressable Population × Market Share % ÷ 100. Population = patients on treatment during the year (client Q-01b).

**Medicare spend in calendar year Y** = sum over indications of US revenue(Y) × Payer Mix (% Medicare) ÷ 100.

**IRA threshold for selection year Y:**
- the published value for Y, if there is one;
- otherwise the latest published value grown by **2.63% per year** (client Q-02).

Today: $206,680,891 for 2026, so 2030 = $229,296,614 and 2038 = $282,222,914. MFN thresholds are fixed: **$100M** (GLOBE, Part B) and **$69M** (GUARD, Part D).

**IRA timeline year T:**
1. First non-orphan indication = the earliest US FDA Approval Timing among indications with FDA Orphan Drug Designation = No.
2. Add **84 months** (Small molecule) or **132 months** (all other modalities).
3. T = that year if the month is January or February (selection is on 1 February), otherwise the next year.

Examples: approved Jan 2030 → T = 2037. Approved Mar 2030 → T = 2038.

**Generic entry year G** (Input Fields 20261120 / Demo UI v11) = max(**USA Patent Expiry Date**, earliest **US FDA Approval Timing** year across the US-launched indications + **USA End of Regulatory Exclusivity Period** rounded **up** to whole years) (R14). Example: approval 2030 + 5.5 years → 2036.

**JCA indication order:**
1. EU EMA Approval year;
2. ties broken by EU MAA Submission (year, month);
3. then the order entered.

**Dates:** US FDA approval, US launch and EU MAA submission are year-month inputs (`{"year","month"}`). EU EMA approval, EU launch and USA patent expiry are plain years. A missing or year-only month counts as January (the conservative reading). Parameter dates such as `"2028-01"` include that month.
Quarter-only dates from documents ("Q3 2030") are stored as the **first month of the quarter** (Jul 2030) by the extraction (R5).

---
## 5. Decision trees

Notation:
- `Pass` is shown on the page as **Inclusion Trigger**, and `Not met` as **Policy Exclusion**.
- A Not met stops IRA and MFN; their remaining steps show **Not evaluated**.
- Text in quotes is the on-screen text (`{…}` filled at run time).
- Parameter names in `this style` are keys in `policy_rule.params`.

### 5.0 Launch category switch-off (before every policy)

```
Launch category (§4, from Launch Markets of all included indications)
├─ none (no US, no EU country)  → IRA, MFN, JCA, EU-GPL: Not in scope, tag "No US or EU launch" (all steps Not evaluated)
├─ US only (US, no EU country)  → JCA:    Not in scope, tag "US-only launch" (all JCA steps Not evaluated)
│                                  EU-GPL: Not in scope, tag "US-only launch" (all EU-GPL steps Not evaluated)
├─ EU only (no US)              → IRA:    Not in scope, tag "EU-only launch" (all IRA steps Not evaluated)
│                                  MFN:    Not in scope, tag "EU-only launch" (all MFN steps Not evaluated)
└─ global (US and an EU country) → all four policies run their trees
```

### 5.1 IRA – Medicare price negotiation (asset; all must pass, in order)

```
IRA   (indications: included and launched in the US)
├─ 01 IRA-ELIG-01 Medicare population
│     Any included indication with Payer Mix (% Medicare) > payer_mix_above (0)?
│     ├─ No  → Not met "No Medicare population"                                   → IRA Not in scope
│     └─ Yes → Pass "Yes"
├─ 02 IRA-ELIG-02 Medicare coverage — Mode of Administration (Medicare Coverage)
│     ├─ in part_a_options "Inpatient (Medicare Part A)"
│     │      → Not met "Excluded: inpatient (Medicare Part A)"                      → IRA Not in scope
│     ├─ in part_b_options → Pass "Part B (HCP-administered)"
│     └─ in part_d_options → Pass "Part D"
├─ 03 IRA-ELIG-03 Non-orphan indication
│     Any included indication with FDA Orphan Drug Designation = non_orphan_value ("No")?
│     ├─ No  → Not met "All indications are FDA orphan-designated"                 → IRA Not in scope
│     └─ Yes → Pass "Indication {n} is non-orphan"
├─ (calculated first, shown at step 05) timeline year T (§4)
├─ 04 IRA-ELIG-04 Medicare spend above threshold
│     ├─ T > last forecast year + 1
│     │      → Not met "Selection year is outside the 15-year forecast"            → IRA Not in scope
│     └─ earliest selection year S ≥ T with Medicare spend(S + spend_year_offset (−1)) > threshold(S)
│        ├─ none  → Not met "Medicare spend stays below the threshold"             → IRA Not in scope
│        └─ found → Pass "Medicare spend ${spend}M in {S−1} is above the ${threshold}M threshold"
├─ 05 IRA-ELIG-05 Selection timeline (information step, always Pass; own step, client Q-04)
│     → Pass "MFP eligibility Feb {S} · MFP application Jan {S + mfp_effective_offset_years (2)}"
└─ 06 IRA-ELIG-06 No generic or biosimilar before selection
      G = max(USA Patent Expiry Date, first US FDA approval year + regulatory exclusivity years)
      ├─ G ≤ S → Not met "Generic entry {G} is on or before selection {S}"          → IRA Not in scope
      └─ G > S → Pass "Generic entry {G} is after selection {S}"
                 (entry after selection still leaves the asset subject to IRA, E-08)
→ IRA Inclusion · chip "Inclusion – eligible since {S}"
```

Worked example: small molecule, approved Jan 2030 → T = 2037. Spend first above the threshold in calendar 2040 → S = 2041, MFP application 1 Jan 2043. Patent expiry 2045, exclusivity 5 years → G = max(2045, 2035) = 2045 > 2041 → Pass. **IRA eligible since 2041.**

### 5.2 MFN – Most Favored Nation pricing (asset; all must pass, in order)

```
MFN   (indications: included and launched in the US)
├─ 01 MFN-ELIG-01 Launch region
│     Launch category = required_launch_category ("global")?
│     ├─ No  → Not met "US-only launch" / "EU-only launch"                         → MFN Not in scope
│     └─ Yes → Pass "Global launch (US and EU)"
├─ 02 MFN-ELIG-02 Medicare population
│     Any included indication with Payer Mix > payer_mix_above (0)?
│     ├─ No  → Not met "No Medicare population"                                   → MFN Not in scope
│     └─ Yes → Pass "Yes"
├─ 03 MFN-ELIG-03 Coverage and MFN model — Mode of Administration (Medicare Coverage)
│     ├─ in part_a_options "Inpatient (Medicare Part A)"
│     │      → Not met "Excluded: inpatient (Medicare Part A)"                      → MFN Not in scope
│     ├─ in part_b_options (Outpatient, HCP-administered) → model GLOBE → Pass "Part B → GLOBE"
│     └─ in part_d_options (Outpatient, patient-administered) → model GUARD → Pass "Part D → GUARD"
├─ 04 MFN-ELIG-04 Medicare spend above threshold
│     Any forecast calendar year with Medicare spend > threshold_part_b_usd ($100M, GLOBE)
│                                                  or threshold_part_d_usd ($69M, GUARD)?
│     ├─ No  → Not met "Medicare spend stays below the ${threshold}M {part} threshold" → MFN Not in scope
│     └─ Yes → Pass "Medicare spend ${spend}M in {year} is above the ${threshold}M {part} threshold"
├─ 05 MFN-ELIG-05 Therapeutic class (one value per asset, Demo UI v11)
│     Therapeutic Class not in excluded_classes ("None of the following")? ("Unknown" counts as covered)
│     ├─ No  → Not met "None of the following (not a covered class)"              → MFN Not in scope
│     └─ Yes → Pass "{class} (covered class)" or "Unknown (treated as covered)"
├─ 06 MFN-ELIG-06 Not cell & gene therapy or plasma-derived
│     Therapeutic Modality in excluded_modalities ("Biologic – plasma-derived", "Cell & gene therapy")?
│     ├─ Yes → Not met "Excluded: {modality}"                                      → MFN Not in scope
│     └─ No  → Pass "{modality} (not excluded)"
└─ 07 MFN-ELIG-07 Non-orphan indication (GLOBE and GUARD)
      Any included indication with FDA Orphan Drug Designation = "No"?
      ├─ No  → Not met "All indications are FDA orphan-designated"                 → MFN Not in scope
      └─ Yes → Pass "Indication {n} is non-orphan"
→ MFN Inclusion · chip "Inclusion – eligible since {Y}",
  Y = latest of (first year spend > threshold, first non-orphan FDA approval year,
                 first EU launch year, or EU EMA approval year if EU Launch Timing is blank)
```

### 5.3 JCA – EU Joint Clinical Assessment (each indication; any trigger)

```
JCA
├─ Indications: included, launched in an EU country, EU MAA not "Not pursuing", in JCA order (§4)
├─ For each indication i, in order (all 5 triggers shown as "Triggers" / "Not triggered"; any one = in scope):
│   ├─ 01 JCA-SCOPE-01 New oncology active substance
│   │     Indicated in the Treatment of Cancer in cancer_values ("Yes", "Uncertain")
│   │     AND EU MAA Submission ≥ maa_from (2025-01)
│   │     → "Triggers: oncology indication" (+ " (answer "Uncertain", treated as Yes)")
│   ├─ 02 JCA-SCOPE-02 Advanced therapy (ATMP)
│   │     Therapeutic Modality in atmp_modalities ("Cell & gene therapy") → "Triggers: advanced therapy"
│   ├─ 03 JCA-SCOPE-03 Orphan medicine (from 2028)
│   │     EMA Orphan Designation in orphan_values ("Orphan", "Breakthrough Orphan")
│   │     AND EU MAA Submission ≥ maa_from (2028-01) → "Triggers: orphan medicine, MAA {year}"
│   ├─ 04 JCA-SCOPE-04 Any new active substance (from 2030)
│   │     EU MAA Submission ≥ maa_from (2030-01) → "Triggers: MAA 2030 or later"
│   ├─ 05 JCA-SCOPE-05 New indication of an assessed product
│   │     Any earlier indication (in JCA order) is in scope → "Triggers: Indication {n} is in scope"
│   └─ Any trigger? Yes → indication i in scope since its EU MAA year · No → "Not triggered" on all five
├─ No indication in scope (or none pursuing an EU MAA) → JCA Not in scope
└─ At least one in scope → JCA Inclusion · chip "Inclusion – eligible since {MAA year}" (Indication {n}),
                           n = the first in-scope indication in JCA order
```

Triggers 01, 03 and 04 are tested on **every** indication (client Q-06). Our reading of the HTA Regulation, that later indications are in scope only through trigger 05, was explained to the client; they kept "every indication".

### 5.4 EU-GPL – EU General Pharmaceutical Legislation (asset; tiered)

```
EU-GPL
├─ M = earliest EU MAA Submission across included indications launched in an EU country, ignoring "Not pursuing"
├─ No M (no indication pursuing an EU MAA)
│     → 01 Not evaluated · 02 Not met "Not in scope: no EU MAA planned"           → EU-GPL Not in scope
├─ M < maa_from of GPL-ELIG-01 (2026-12)
│     → 01 Not evaluated · 02 Not met note_before_window "Not in scope: first EU MAA before Dec 2026"
│                                                                                  → EU-GPL Not in scope
├─ 01 GPL-ELIG-01  2026-12 ≤ M ≤ maa_to (2028-12)
│     → 01 Pass "Partially in scope (MAA {Mon YYYY})" · 02 Not evaluated
│     → chip "Inclusion – partially eligible since {year of M}"
└─ 02 GPL-ELIG-02  M ≥ maa_from (2029-01)
      → 01 Not evaluated · 02 Pass "Fully in scope (MAA {Mon YYYY})"
      → chip "Inclusion – fully eligible since {year of M}"
```

"Partially" means in scope of Article 56a of the Directive, or the Article 56a/5a access and supply obligation during transposition. The dates are parameters because the law is still draft (Council position, 29 Sep 2026).

---

## 6. Statuses and on-screen wording (Demo UI v11)

| Where | Wording |
|---|---|
| Step label (IRA, MFN, EU-GPL) | **Inclusion Trigger** (the asset meets the criterion) · **Policy Exclusion** (the asset meets an exclusion and is exempt) · **Not evaluated** |
| Step label (JCA) | **Triggers** · **Not triggered** |
| Policy chip, in scope | **Inclusion – eligible since {year}** (no checkmark). EU-GPL: **Inclusion – partially eligible since {year}** / **Inclusion – fully eligible since {year}** |
| Policy chip, not in scope | **Not in scope**, plus the reason tag "US-only launch" / "EU-only launch" when the launch category switched it off |
| IRA timeline boxes | **MFP eligibility** (selection, February) · **MFP application** (MFP effective, 1 January). Price publication: November |
| Text under each step | `policy_rule.pass_text` / `fail_text` (shown in the trees above) |

- **No "Pending":** there is no manual review in eligibility. Uncertain answers are treated conservatively: "Uncertain" cancer counts as Yes, and an "Unknown" class counts as covered.
- The check texts are final as drafted (your decision, 18 Nov; no client sign-off).

---
## 7. Database

**Production is PostgreSQL**; SQLite is only for local development. Both files define the same 3 tables, 1 view and 1 trigger with the same columns (23).

| Table | One row per | Columns |
|---|---|---|
| `policy` | policy (4) | `policy_code` (key) · `policy_name` · `region` (US / EU, for the switch-off) · `version_label` (placeholder, E-25) · `sources` (JSON list of {title, url}) |
| `policy_rule` | check (20) | `rule_id` (key, e.g. IRA-ELIG-01) · `policy_code` · `step` (unique per policy) · `rule_name` · `rule_kind` (check / information / trigger / window) · `pass_text` · `fail_text` · `params` (JSON object, §7.3) · `version` |
| `eligibility_result` | asset × scenario × policy (4 per asset, plus 4 per saved scenario) | `asset_id` · `scenario_id` (NULL = the asset's real inputs; else a saved scenario, R21) · `policy_code` (unique together) · `status` (in_scope / not_in_scope) · `tier` (EU-GPL partial / full) · `in_scope_since` · `reason_tag` · `checks` (JSON list of check outcomes, one per rule, per indication for JCA, Not evaluated included) · `computed` (JSON: dates, yearly spend, model, launch category, JCA indications) · `evaluated_at` (**set by the engine to when it read the inputs**; no default) |
| `eligibility_outdated` (view) | asset × scenario × reason | results that are out of date → re-assessment needed (C-11), for real results and saved scenarios alike. Reasons: **rule changed, rule removed, rule added, inputs changed** (one of the 20 eligibility inputs written after the run, R18), **asset changed** (`asset.updated_at` after the run) |
| trigger `policy_rule_version` | – | any UPDATE that changes a rule's content raises its `version` (unless the script sets `version` itself) |

**`checks` item:** `{"rule_id", "rule_version", "indication_id" (JCA only), "state": pass / not_met / not_evaluated, "display_text" (only when evaluated), "inputs_used": [{"input_id", "indication_id", "value", "source", "status"}]}`.

**How the database is set up and changed** (updated 25 Nov to the app's `init_db.py`, which builds local SQLite and Databricks Lakebase alike)

- **E1:** `python db/init_db.py` creates the eligibility tables through `eligibility_schema.ensure_schema()` (see the patch). Our PostgreSQL and SQLite files are run as written, not through the app's SQLite-to-PostgreSQL translation, because of the JSON checks, trigger and view.
- **E2:** base data with `python db/init_db.py --seed-eligibility`, loaded only when `policy` is empty (like `--seed-demo`). `--fresh` deletes the local file, so load it again afterwards.
- **E3:** the app keeps `*_at` as ISO text; the PostgreSQL view casts them (`updated_at::timestamptz`). Tested with text timestamps.
- **E4:** who may run eligibility (R24) = the user's role **on that asset** (`user_asset.role_code`, roles are per asset since 25 Nov) has `can_edit`; Admins may open every asset.
- **E5:** `asset_id` is `bigint` here and works as a foreign key whether the app's id is integer or bigint (tested with integer).

By hand, without `init_db.py`:
1. Run the table definitions (`eligibility schema postgres.sql` in production, `… sqlite.sql` locally). They are safe to re-run.
2. Run `eligibility seed data.sql` **once, by hand**. It inserts the base data in one transaction. A second run fails on the primary key and changes nothing (tested on both databases).
3. Later changes are small UPDATE scripts (e.g. a new published IRA threshold: add the year to `params.threshold_usd`). The trigger raises the rule's version, so assessed assets appear in `eligibility_outdated`.

**Tested 23 Nov:**
- **PostgreSQL 16 (re-run 25 Nov with the extended view, saved scenarios and the eligibility-input filter; 32 checks):** both files load; table definitions twice; seed once, and a second seed run is rejected with nothing changed; 17 bad inserts rejected (including a result without `evaluated_at`); the version trigger; the realistic run (25 check items); each re-assessment reason (rule changed / removed / added, inputs changed, asset changed) appears and clears on re-run; cascade delete.
- **SQLite 3.50.4** (`test_eligibility_schema.py`): the same checks (11 rejections; SQLite cannot check inside JSON lists).

### 7.1 Entity-relationship diagram

Solid lines are foreign keys. Dashed lines are references stored inside JSON (not foreign keys; the engine checks them). `asset` and `indication` are existing app tables.

```mermaid
erDiagram
    policy {
        text policy_code PK "IRA, MFN, JCA, EU-GPL"
        text policy_name
        text region "US or EU"
        text version_label "placeholder (E-25)"
        jsonb sources "list of title and https url"
    }
    policy_rule {
        text rule_id PK "e.g. IRA-ELIG-01"
        text policy_code FK, UK "unique with step"
        smallint step UK
        text rule_name
        text rule_kind "check, information, trigger, window"
        text pass_text "on-screen text"
        text fail_text "NULL for information/window"
        jsonb params "parameters, one key each"
        int version "raised by trigger on change"
    }
    eligibility_result {
        bigint asset_id PK, FK
        text policy_code PK, FK
        text status "in_scope or not_in_scope"
        text tier "EU-GPL: partial or full"
        smallint in_scope_since
        text reason_tag "e.g. US-only launch"
        jsonb checks "outcomes with rule_id and rule_version"
        jsonb computed "dates, spend, launch category, JCA indications"
        timestamptz evaluated_at
    }
    eligibility_outdated {
        bigint asset_id "VIEW: re-assessment needed (C-11)"
    }
    asset {
        bigint asset_id PK "existing app table"
    }
    indication {
        bigint indication_id PK "existing app table"
        bigint asset_id FK
    }

    policy             ||--o{ policy_rule          : "has checks"
    policy             ||--o{ eligibility_result   : "is assessed in"
    asset              ||--o{ eligibility_result   : "has results (one per policy, cascade delete)"
    asset              ||--o{ indication           : "existing link"
    policy_rule        ||..o{ eligibility_result   : "checks[].rule_id and rule_version (JSON)"
    indication         |o..o{ eligibility_result   : "checks[].indication_id (JCA, JSON)"
    asset              ||..o| eligibility_outdated : "flagged by view"
```

### 7.2 What the engine must enforce (and what the database enforces)

The engine must do each of these and fail closed (refuse to run or save):

| # | Engine responsibility | Why the database cannot |
|---|---|---|
| 1 | Check each rule's `params` on load: every key the rule needs is present with the right type (number, text, "YYYY-MM", list, number by year) | `params` is one JSON object; the database only checks that it is an object |
| 2 | Write `checks` items only for existing `rule_id`s with their current `version`, one per rule (per indication for JCA), in step order | They are JSON items, not rows with foreign keys |
| 3 | Re-run eligibility when an indication is removed or unticked, so its JCA entry goes | JCA indications are inside JSON |
| 4 | On SQLite only: each `checks` item has `rule_id`, `rule_version`, a valid `state`, and `display_text` exactly when evaluated; each source link has a title and an https URL | SQLite cannot check inside JSON lists (PostgreSQL does, in production) |

**Enforced by the database:**
- keys and foreign keys, and one rule per step;
- `fail_text` required for checks and triggers;
- `params`, `sources`, `checks` and `computed` are valid JSON of the right shape;
- one result row per asset and policy, deleted with the asset;
- tier only for EU-GPL, and "eligible since" exactly when in scope;
- the version raised on any rule change (trigger);
- on PostgreSQL also: every `checks` item and source link.

### 7.3 Parameter reference (`policy_rule.params`)

41 keys on 18 rules (IRA-ELIG-06 and JCA-SCOPE-05 have none). Values are the base data in `eligibility seed data.sql`.

| Rule | Key | Type | Value | Unit | Meaning |
|---|---|---|---|---|---|
| IRA-ELIG-01 | `payer_mix_above` | number | 0 | % | Payer Mix must be above this value in at least one indication (E-04) |
| IRA-ELIG-02 | `part_a_options` | list | Inpatient (Medicare Part A) |  | Mode of Administration options that are Medicare Part A (inpatient): Not met for IRA (client Q-05, 20 Nov) |
| IRA-ELIG-02 | `part_b_options` | list | Outpatient, HCP-administered (Medicare Part B) |  | Mode of Administration options treated as Part B |
| IRA-ELIG-02 | `part_d_options` | list | Outpatient, patient-administered (Medicare Part D) |  | Mode of Administration options treated as Part D |
| IRA-ELIG-03 | `non_orphan_value` | text | No |  | FDA Orphan Drug Designation value meaning non-orphan |
| IRA-ELIG-04 | `threshold_usd` | number by year | 2026: 206,680,891 | USD | Published IRA threshold for 2026 selections (E-07). Add a row per year as CMS publishes values |
| IRA-ELIG-04 | `threshold_growth_rate` | number | 0.0263 | per year | Growth applied after the latest published threshold (client Q-02: 2.63%, IRA output model) |
| IRA-ELIG-04 | `spend_year_offset` | number | -1 | years | Selection in year Y uses Medicare spend of year Y + offset (client Q-03: year before selection) |
| IRA-ELIG-04 | `duration_cap_months` | number | 12 | months | Cap on treatment duration in the calculated revenue (client Q-01b) |
| IRA-ELIG-04 | `note_outside_forecast` | text | Selection year is outside the 15-year forecast |  | Not met text when the timeline year is after the last forecast year + 1 |
| IRA-ELIG-05 | `small_molecule_value` | text | Small molecule |  | Therapeutic Modality value that uses months_small_molecule |
| IRA-ELIG-05 | `months_small_molecule` | number | 84 | months | Small molecule: 7 years after first non-orphan FDA approval (E-09) |
| IRA-ELIG-05 | `months_other` | number | 132 | months | All other modalities: 11 years (E-09) |
| IRA-ELIG-05 | `selection_month` | number | 2 | month | Selection happens on 1 February each year |
| IRA-ELIG-05 | `mfp_effective_offset_years` | number | 2 | years | MFP effective 1 January, selection year + 2 |
| MFN-ELIG-01 | `us_markets` | list | US |  | Launch Markets countries that count as US |
| MFN-ELIG-01 | `eu_markets` | list | Germany · France · Spain · Italy · Other EU markets |  | Launch Markets countries that count as EU (UK and Japan are neither, Demo UI v11) |
| MFN-ELIG-01 | `required_launch_category` | text | global |  | Launch category that passes (global = US and EU across indications; E-11) |
| MFN-ELIG-02 | `payer_mix_above` | number | 0 | % | Payer Mix must be above this value in at least one indication |
| MFN-ELIG-03 | `part_a_options` | list | Inpatient (Medicare Part A) |  | Mode of Administration options that are Medicare Part A (inpatient): Not met for MFN (you, 23 Nov) |
| MFN-ELIG-03 | `part_b_options` | list | Outpatient, HCP-administered (Medicare Part B) |  | Mode of Administration options mapped to GLOBE |
| MFN-ELIG-03 | `part_d_options` | list | Outpatient, patient-administered (Medicare Part D) |  | Mode of Administration options treated as Part D |
| MFN-ELIG-03 | `part_b_model` | text | GLOBE |  | MFN model for Part B |
| MFN-ELIG-03 | `part_d_model` | text | GUARD |  | MFN model for Part D |
| MFN-ELIG-04 | `threshold_part_b_usd` | number | 100,000,000 | USD | Annual Medicare spend threshold, Part B (E-14, final) |
| MFN-ELIG-04 | `threshold_part_d_usd` | number | 69,000,000 | USD | Annual Medicare spend threshold, Part D (E-14, final) |
| MFN-ELIG-05 | `excluded_classes` | list | None of the following |  | Therapeutic Class values that are not covered |
| MFN-ELIG-05 | `note_unknown` | text | Unknown (treated as covered) |  | Pass text when the class is Unknown |
| MFN-ELIG-06 | `excluded_modalities` | list | Biologic – plasma-derived · Cell & gene therapy |  | Modalities excluded from MFN (E-16) |
| MFN-ELIG-07 | `non_orphan_value` | text | No |  | FDA Orphan Drug Designation value meaning non-orphan |
| JCA-SCOPE-01 | `cancer_values` | list | Yes · Uncertain |  | Indicated in the Treatment of Cancer values that trigger ("Uncertain" treated as Yes) |
| JCA-SCOPE-01 | `maa_from` | year-month | 2025-01 |  | Oncology / ATMP wave start (redundant today, kept per decision Q29) |
| JCA-SCOPE-01 | `note_uncertain` | text | (answer "Uncertain", treated as Yes) |  | Added to the pass text when the answer is Uncertain |
| JCA-SCOPE-02 | `atmp_modalities` | list | Cell & gene therapy |  | Modalities treated as ATMP (E-19) |
| JCA-SCOPE-03 | `orphan_values` | list | Orphan · Breakthrough Orphan |  | EMA Orphan Designation values that trigger (E-20) |
| JCA-SCOPE-03 | `maa_from` | year-month | 2028-01 |  | Orphan wave start (January counts, decision Q38) |
| JCA-SCOPE-04 | `maa_from` | year-month | 2030-01 |  | All new active substances wave start (January counts) |
| GPL-ELIG-01 | `maa_from` | year-month | 2026-12 |  | Partially in scope window start (inclusive, E-23) |
| GPL-ELIG-01 | `maa_to` | year-month | 2028-12 |  | Partially in scope window end (inclusive) |
| GPL-ELIG-02 | `maa_from` | year-month | 2029-01 |  | Fully in scope from (E-23) |
| GPL-ELIG-02 | `note_before_window` | text | Not in scope: first EU MAA before Dec 2026 |  | Not met text when the first MAA is before the GPL-ELIG-01 window |

---

## 8. Inputs used by eligibility (Input Fields 20261120)

The engine reads `input_value` by asset, input and (for indication-level inputs) indication. **Checked 23 Nov against the app database (`applicaiton db/app_db.sqlite`, read-only):** all 20 ids exist with this level, and every option-valued parameter uses the app's exact option text. `test_eligibility_schema.py` repeats this check whenever that file is present.

| Input (workbook label) | Level | `input.id` used | Used by |
|---|---|---|---|
| Launch Markets (multi-select: US, Japan, Germany, France, Spain, Italy, UK, Other EU markets) | indication | `launch_markets` | launch category (§4): switch-off and MFN-ELIG-01 |
| Payer Mix (% Medicare) | indication | `payer_mix_medicare` | IRA-ELIG-01, -04 · MFN-ELIG-02, -04 |
| Mode of Administration (Medicare Coverage) | asset | `mode_of_administration_medicare_coverage` | IRA-ELIG-02 · MFN-ELIG-03, -04 |
| FDA Orphan Drug Designation | indication | `fda_orphan_drug_designation` | IRA-ELIG-03, -05 · MFN-ELIG-07 · MFN since |
| Expected USA YoY Revenue (Year 1-15) | indication | `expected_usa_yoy_revenue_year_1_15` | spend (IRA-ELIG-04, MFN-ELIG-04) |
| Size of USA YoY Addressable Population (Year 1-15) | indication | `size_of_usa_yoy_addressable_population_year_1_15` | spend, when revenue is blank |
| Expected USA YoY Market Share (Year 1-15) | indication | `expected_usa_yoy_market_share_year_1_15` | spend, when revenue is blank |
| Average Treatment Duration | indication | `average_treatment_duration` | spend, when revenue is blank |
| Expected YoY WAC Pricing Opportunity (Year 1-15) | asset | `expected_yoy_wac_pricing_opportunity_year_1_15` | spend, when revenue is blank |
| US Launch Timing | indication | `us_launch_timing` | Year 1 anchor (§4) |
| US FDA Approval Timing | indication | `us_fda_approval_timing` | Year 1 fallback · IRA timeline (IRA-ELIG-05) · generic year · MFN since |
| USA Patent Expiry Date | asset | `usa_patent_expiry_date` | generic year (IRA-ELIG-06) |
| USA End of Regulatory Exclusivity Period | asset | `usa_end_of_regulatory_exclusivity_period` | generic year (IRA-ELIG-06) |
| Therapeutic Modality | asset | `therapeutic_modality` | IRA-ELIG-05 · MFN-ELIG-06 · JCA-SCOPE-02 |
| Therapeutic Class | asset (v11; the file still says indication) | `therapeutic_class` | MFN-ELIG-05 |
| Indicated in the Treatment of Cancer (tagged US, required when the EU is launched) | indication | `indicated_in_the_treatment_of_cancer` | JCA-SCOPE-01 |
| EU MAA Submission Timing (+ "Not pursuing") | indication | `eu_maa_submission_timing` | JCA-SCOPE-01, -03, -04, -05 · GPL-ELIG-01, -02 |
| EMA Orphan Designation | indication | `ema_orphan_designation` | JCA-SCOPE-03 |
| EU EMA Approval Timing (+ "Not pursuing") | indication | `eu_ema_approval_timing` | JCA order · MFN since (fallback) |
| EU Launch Timing | indication | `eu_launch_timing` | MFN since |

**Not used by eligibility** (captured only, Demo UI v11):
- Japan PMDA Approval Timing and Japan Launch Timing (the workbook ticks them for MFN, JCA and EU-GPL);
- Part B ASP and Part D rebates;
- ATC Class;
- the ex-US forecast inputs;
- EU Number of Therapeutic Alternatives;
- Phase of Development (decision Q36).

---

## 9. Open items and assumptions

| # | Assumption to confirm | Why it matters |
|---|---|---|
| A1 | A blank year inside a 15-year series counts as 0 | Spend in that year can only be lower |
| A2 | EU-GPL step states: Partially → step 01 Pass, step 02 Not evaluated; Fully → 01 Not evaluated, 02 Pass; none or too early → 02 Not met | What the page shows per tier |

Decided 25 Nov: the WAC series start (was A1 → R13) and Japan/UK-only assets (was A4 → R9, new category "none").

Resolved 23 Nov: the input ids and option texts match the app database (§8). One mismatch was fixed: the app's option is **"Cell & gene therapy"** (capital C), and the seed now uses it.

**Deferred (not eligibility):**
- EU-GPL "Partially" shows only Section C considerations (Q46).
- MFN degree-of-impact questions (Q40).
- Generic entry after selection: possible removal from IRA under the statute (Q17 caveat).
- Past assessments (C-09 / C-10): results are per asset and replaced by each run. Keeping read-only past assessments needs an assessment table in the app first.

**Demo differences to keep in mind:** Demo UI v11 still computes IRA years the v10 way (launch + 6/10 years), not the agreed rule (FDA approval + 84/132 months to 1 February). Its MFP publication year (negotiation + 1) is logged in `docs/Demo UI v11 – Pending Confirmations.xlsx` (row 8). The engine follows this document.

---

## 10. Changes needed in the app

- **Mode of Administration (Medicare Coverage):** option "Inpatient (Medicare Part A)" (already in Input Fields 20261120). Update the CDP extraction spec and existing `input_value` rows that hold "Inpatient (Medicare Part B)".
- **Launch Markets:** multi-select of countries per indication (v11). The engine derives the launch category (§4).
- **Generic entry:** remove "Expected Date of Generic / Biosimilar Entry in USA". Add USA Patent Expiry Date and USA End of Regulatory Exclusivity Period (both Required, US).
- **Therapeutic Class:** one value per asset, on Asset setup (v11).
- **"Not pursuing"** option on EU MAA Submission Timing and EU EMA Approval Timing (Q28). Not in the app database yet.
- **Input catalogue gaps found in the app database (23 Nov):**
  - Average Treatment Duration and Size of USA YoY Addressable Population have no conditional rule. They need "required when US revenue is not entered" (Inputs sheet I-02 to I-04).
  - EU MAA Submission Timing is tagged only for EU-GPL; tag JCA too (Q30).
  - Launch Markets is tagged only for MFN, but the launch category also switches IRA, JCA and EU-GPL.
- **Required flags:**
  - US FDA Approval Timing Required; US / EU Launch Timing Optional;
  - US revenue **or** population + market share (%) + average treatment duration, per indication;
  - US inputs only for US launches, EU inputs only for EU launches, with Indicated in the Treatment of Cancer counted as an EU input;
  - Japan inputs never block eligibility.
- **Help text** on "Cell & gene therapy": "incl. cellular immunotherapies, cancer vaccines and other advanced therapies (ATMPs)" (Q39).
- **Database:** add the eligibility tables to production (PostgreSQL) and local (SQLite) set-up, load `eligibility seed data.sql` once, and set `PRAGMA foreign_keys = ON` on SQLite connections.
- **Engine:** build it (§2–§5), replacing the demo's eligibility logic, which differs from the agreed rules (Appendix B).
- **From the updated `init_db.py` (25 Nov):** apply `init_db.py eligibility.patch`, and put `eligibility_schema.py` plus the three .sql files in the app's `eligibility/` folder. `updated db/README.md` (16 Nov) is out of date: it still lists roles admin/editor/viewer, 59 inputs, and the CDP extraction option "Inpatient (Medicare Part B)". The CDP spec must output **"Inpatient (Medicare Part A)"**, or extracted values will not match the input options.
- **From the 25 Nov review (§11):**
  - re-extraction keeps indication ids stable (R1), and keeps user-entered/edited values, showing the new AI value as a suggestion (R2);
  - the run gate blocks on unresolved conflicts (R3) and checks required inputs per indication by region (R8);
  - extraction stores quarter-only dates as the first month of the quarter (R5);
  - the app stamps `asset.updated_at` when indications change or values are cleared (R17);
  - Start New Assessment deletes the asset's eligibility results (R20);
  - a saved-scenario table, with saved scenarios writing eligibility results under their `scenario_id` (R21);
  - the Impact page re-runs eligibility first when flagged (R22);
  - every eligibility endpoint checks asset access (R23), and Admin, Editor and Collaborator may run it (R24);
  - SQLite foreign keys on for every connection (R25); a read-only runtime role for the rules tables (R26); `timestamptz` timestamps in PostgreSQL (R27).

---

---

## 11. Adversarial review: asset data submission → eligibility (25 Nov)

**Sent for client confirmation (25 Nov):** `docs/Demo UI v11 – Pending Confirmations.xlsx`, sheet **"Eligibility confirmations"**, items 1–14 (on the "Pending confirmations" sheet, the old row 4, inpatient Part A vs Part B, was removed on 25 Nov as answered by the client on 20 Nov; the rows below moved up). These are the 14 decisions that change eligibility results or required inputs:
- R7, R8, R9 + switch-off;
- inpatient and MFN;
- Uncertain/Unknown;
- no Pending;
- R3, R4, R5;
- generic year (Q17 + R14), MFN "eligible since", first EU MAA, R13, R24.

Each row has options, the current design, a recommendation and a Response column.

We walked the whole path looking for ways it can give a wrong, stale or missing result:
- upload and AI extraction;
- inputs and indications;
- the run gate and the engine;
- saved results, the re-assessment flag and the other pages.

**Verified** means checked against the app database (`applicaiton db/app_db.sqlite`, structure and formats only) or by the tests. **From readme** means it follows from `current_application_db_readme.md` and needs confirming in the app code. **Decision** names who decides.

### 11.1 Data submission and extraction

| # | Severity | What can go wrong | Basis | Recommendation | Decision |
|---|---|---|---|---|---|
| R1 | High | **Re-extraction replaces the asset's indication rows**, so indications get new ids. User-entered indication-level values that extraction does not rewrite (Payer Mix, Launch Markets, FDA/EMA orphan, cancer, revenue series…) still point at the old ids. The app's foreign keys are NO ACTION and SQLite has them off by default, so they are orphaned or the delete fails. Eligibility then sees those inputs as missing, or drops indications. | From readme; FKs verified | Keep indication ids stable on re-extraction: match by name or position and update in place; untick instead of delete | App team |
| R2 | High | **Extraction deletes every value of its spec's inputs, user edits included.** A corrected FDA approval date, EU MAA date, phase or Mode of Administration silently reverts to the AI value. The re-assessment flag fires, but nobody sees why. | From readme | Keep `entered` / `edited` rows on re-extraction and show the new AI value as a suggestion | **Decided 25 Nov (you): keep user values; new AI value shown as a suggestion** |
| R3 | High | **Conflicts:** when a file states two values, extraction stores a JSON list (chosen value first). Single-value inputs (select, year, year-month) can therefore arrive as lists. None exist today. | Readme; verified 0 today | The run gate treats an unresolved conflict as **missing** ("choose a value"); the engine never takes the first item silently | **Decided 25 Nov (you): block until resolved** |
| R4 | Medium | **Unconfirmed AI values** (status `ai_extracted`, possibly low confidence) feed eligibility directly. Nothing records that a person accepted them. | Verified (statuses: entered, ai_extracted) | "Confirm & run" counts as accepting all values, but **low-confidence** eligibility inputs must be opened and confirmed first | **Decided 25 Nov (you): "Confirm & run" accepts all values, whatever the confidence** |
| R5 | Medium | **Quarter-only dates:** extraction drops the quarter (`month` null). We read a missing month as January, which can move the IRA timeline and EU windows earlier by up to 11 months. | Readme | Store the first month of the quarter when extracting; keep January for year-only | **Decided 25 Nov (you): first month of the quarter** |
| R6 | Low | "MAA planned without a date" arrives as `{year: null, month: null}` and is treated as missing, which blocks the run until entered or set to "Not pursuing" | Readme | Accept; the run gate message should say "date or Not pursuing" | – |

### 11.2 Run gate and which indications count

| # | Severity | What can go wrong | Recommendation | Decision |
|---|---|---|---|---|
| R7 | **High** | **Launch Markets is per indication, but each policy uses all included indications.** An indication launched only in the EU still adds to Medicare spend, can make the asset "non-orphan" for IRA/MFN, and can set the IRA timeline. An EU-only indication can also pass "non-orphan" for IRA. | IRA and MFN use only indications launched in the **US**; JCA and EU-GPL only those launched in an **EU** country | **Decided 25 Nov (you): per region** |
| R8 | High | Required inputs are decided per asset launch category. With per-indication launches, a Japan-only indication would still be asked for FDA approval and Payer Mix. | Require US inputs for indications launched in the US, and EU inputs for indications launched in the EU (follows R7) | **Decided 25 Nov (you): per indication** |
| R9 | Medium | **Japan-only or UK-only assets** fall into "EU only" (A4). IRA and MFN switch off, but EU inputs aren't required, so JCA and EU-GPL have nothing to evaluate. | Add a 4th launch category **"none"** → all four Not in scope, tag "No US or EU launch" | **Decided 25 Nov (you): new category "none"** |
| R10 | Low | No included indication, or an indication with no Launch Markets ticked | Block the run with a clear message | – |

### 11.3 Engine

| # | Severity | What can go wrong | Recommendation | Decision |
|---|---|---|---|---|
| R11 | High | **Run timing:** if `evaluated_at` is the save time, an edit made while the engine runs is missed by the re-assessment flag. | Built in (25 Nov): `evaluated_at` has no default; the engine sets it to the time it read the inputs, and reads them in one transaction | Done |
| R12 | Medium | Two users run the same asset at once | Each run writes all 4 rows in one transaction with its own read time; the UI disables "Run" while a run is in progress | – |
| R13 | Medium | WAC series anchor (A1): which year is Year 1 of the asset-level WAC series | Asset's first US launch year (first among US-launched indications, after R7) | **Decided 25 Nov (you): first US launch year** |
| R14 | Medium | Generic year: exclusivity can be a decimal (e.g. 5.5 years), and the approval month is ignored | Whole years: approval year + exclusivity rounded up | **Decided 25 Nov (you): round up to whole years** |
| R15 | Low | Inconsistent data: an indication marked EU "Not pursuing" for EMA approval but with an MAA date, or the reverse | Run gate warns; MAA date wins for JCA and EU-GPL | – |
| R16 | Low | Percent units: Payer Mix and Market Share are stored 0–100 | Engine divides by 100 (already in §4) | – |

### 11.4 Saved results and re-assessment

The view was extended on 25 Nov (§7). It now flags: **rule changed, rule removed, rule added, inputs changed, asset changed**. Each reason is tested.

| # | Severity | What can go wrong | Recommendation | Decision |
|---|---|---|---|---|
| R17 | High | **Indication edits leave no timestamp** (`indication` has no `updated_at`), and clearing a value may delete its row. Neither would flag the asset. | The app stamps `asset.updated_at` whenever indications are added, renamed, ticked or unticked, or values are cleared. The view already uses it | App team |
| R18 | Medium | **False alarms:** any input write flags the asset, including competitor or clinical inputs eligibility never reads, and saving an unchanged value | Accept for MVP (simple, errs towards re-running), or limit "inputs changed" to the 20 eligibility inputs | **Decided 25 Nov (you): only the 20 eligibility inputs** |
| R19 | Low | Changes to the `policy` table (region, sources, version label) do not flag. Only a region change could alter results | Accept; a region change also needs a rule-version change by hand | – |
| R20 | High | **Start New Assessment** (C-07: blank inputs) leaves the previous eligibility results showing for the new, empty assessment | Start New Assessment deletes the asset's eligibility results. Keeping them as a past assessment (C-09 / C-10) needs an assessment table first | **Decided 25 Nov (you): delete the results** |
| R21 | Medium | **Scenario analysis** (v11: "eligibility under scenario") changes inputs. If it saved results, it would overwrite the real ones | Scenario runs are computed in memory and never written to `eligibility_result` | **Decided 25 Nov (you): store results for saved scenarios only (`scenario_id`); flagged by the same rules.** Unsaved what-ifs are computed on the fly |
| R22 | Medium | The Impact page reads results that are flagged outdated | Show a banner "Eligibility needs re-running", but don't block | **Decided 25 Nov (you): re-run eligibility automatically when the Impact page opens** |

### 11.5 Security, access and operations

| # | Severity | What can go wrong | Recommendation | Decision |
|---|---|---|---|---|
| R23 | High | The view and the results table list every asset. An API that forgets to filter shows other assets' results | Every eligibility endpoint checks the user's access to that asset (`user_asset`; admins all) before reading or running | – (must) |
| R24 | Medium | Who may run eligibility? Collaborators can edit inputs (C-01) but cannot start assessments | Anyone who can edit the asset's inputs can run it (results are derived data) | **Decided 25 Nov (you): anyone who can edit the asset (Admin, Editor, Collaborator)** |
| R25 | Medium | SQLite has foreign keys **off** by default (verified). Without `PRAGMA foreign_keys = ON` on every connection, the cascade and key checks don't happen locally | The app turns it on for every connection | App team |
| R26 | Medium | The runtime role can change rules | Runtime role: read-only on `policy` / `policy_rule`, read/write on `eligibility_result`; seed and rule changes run under a separate admin role. Log each run in `audit_log` ("ran eligibility") | – |
| R27 | Medium | PostgreSQL types: the view compares the app's `updated_at` with `evaluated_at` | **Resolved 25 Nov (E3):** the view casts the app's ISO-text timestamps to `timestamptz`; tested on PostgreSQL 16 with text columns | Done |
| R28 | – | Test status | **Passed 25 Nov on PostgreSQL 16 (32 checks) and SQLite**: rejections, realistic run (25 check items), every re-assessment reason appearing and clearing, a saved scenario flagged and cleared separately (R21), and non-eligibility inputs not flagging (R18) | Done |

---

## Appendix A. Decision history

Source of each decision: **Client** = their answer in the requirements workbook or the questions workbook; **you** = your decision in our sessions (17–23 Nov). Internal question numbers (Q2–Q47) are kept for traceability.

| Q | Date | Decision |
|---|---|---|
| D1 | 23 Nov | **You: fewer columns (37 → 23).** Dropped: assessment_level, combine_rule, result_rule (logic is in code); chip texts and position (UI code); rule_text, requirement_ref, framework texts (documentation); input_ids (the code knows its inputs); category, is_active, updated_at; result_id (asset + policy is the key); params_used in check items. |
| D2 | 23 Nov | **You: PostgreSQL is the main schema** (`eligibility schema postgres.sql`); SQLite is a twin for local development (`eligibility schema sqlite.sql`), with the same tables and columns. |
| F1 | 18 Nov → 23 Nov | Parameters: first one row per parameter (`rule_parameter` table); **20 Nov (option B):** a JSON object on each rule (`policy_rule.params`), and source links a JSON list on each policy. |
| F2 | 18 Nov → 23 Nov | Phase 1: only developers change rules; results record the rule version used; a version change flags assets for re-assessment (C-11). **23 Nov:** a database trigger raises the version on any rule change, so no manual bump. |
| F3 | 18 Nov | One rule ID per check (20): IRA-ELIG-01..06, MFN-ELIG-01..07, JCA-SCOPE-01..05, GPL-ELIG-01..02. Policy version label is a placeholder in the policy table. |
| Q2 | 18 Nov | E-01 "JCA and MFN: any" read as **JCA and EU-GPL**; noted on the EVAP reply sheet. |
| Q3 | 18 Nov | **Phase 1:** rule logic in code. Each rule's **parameters are stored in the DB**, with the same parameter schema for every rule. **Rules are also stored in a table** so the eligibility page can show each rule's ID. No Admin editing or approval workflow in Phase 1. **Phase 2:** Admin changes with draft → approved → published. |
| Q4 | 18 Nov · 20 Nov | **Production database is PostgreSQL** (Lakebase); SQLite is used only for local development (you, 20 Nov). |
| Q5 | 19 Nov | **Client: A** – "follow the forecast when it's provided". Revenue by calendar year from the forecast; fallback Year 1 = indication's US launch year (FDA approval year if blank). |
| Q6 | 19 Nov | **Client: A (Q-01b).** Addressable population = patients on treatment during the year; duration capped at 12 months. Also (a) share entered as %, (c) duration conditionally required, (d) entered revenue wins (inputs I-01 to I-04 agreed). |
| Q7 | 18 Nov | Medicare population passes if Payer Mix > 0 in **any** indication; input range 0–100. |
| Q8 | 18 Nov | **You:** "Uncertain" (Indicated in the Treatment of Cancer) counts as Yes, and "Unknown" (Therapeutic Class) counts as covered (conservative). Built into JCA-SCOPE-01 and MFN-ELIG-05; not asked. |
| Q9 | 18 Nov · 23 Nov | Keep the switch-off: US only → JCA and EU-GPL Not in scope; EU only → IRA and MFN Not in scope. Region-specific inputs are required only for the launched region(s). **23 Nov (Demo UI v11):** Launch Markets is a multi-select of countries per indication; the launch category is derived (§4). |
| Q10 | 18 Nov | **You:** if the IRA timeline year falls after the 15-year forecast, the spend check is Not met with the note "Selection year is outside the 15-year forecast" (IRA-ELIG-04). Taken out of the client workbook and built into the rule. |
| Q11 | 20 Nov · 23 Nov | **Client: B (Q-05), updated 20 Nov:** "Apologies, my previous response was incorrect. Please change to Part A and exclude for IRA." The option is **'Inpatient (Medicare Part A)'**; IRA-ELIG-02 is a real check (Policy Exclusion). **You, 23 Nov: inpatient is not in scope for MFN either** (MFN-ELIG-03 is a real check). (Earlier answer, 19 Nov: A, keep Part B.) |
| Q12 | 19 Nov | **Client: C – grow by 2.63% per year** ("referring to the IRA output model"). Threshold(Y) = $206,680,891 × 1.0263^(Y − 2026), rounded to the dollar. E.g. 2030 $229.3M · 2035 $261.1M · 2038 $282.2M · 2040 $297.3M · 2045 $338.5M. Stored as yearly parameter rows, so published values can replace projections. |
| Q13 | 19 Nov | **Client: A (Q-03).** Spend of calendar year Y−1 is compared with the year-Y threshold. |
| Q14 | 19 Nov | **Client: A (Q-03).** 'In scope since' = earliest selection year where the timeline and the spend test are both met. |
| Q15 | 18 Nov | February approval month treated as approved on 1 Feb → eligible in that year's cycle. |
| Q16 | 18 Nov | 11-year (132-month) IRA timeline for **every modality except small molecule**, including plasma-derived. |
| Q17 | 18 Nov · 23 Nov | **You:** the generic entry year is compared with the 'In scope since' year (IRA-ELIG-06). **23 Nov (Input Fields 20261120 / v11):** the generic year is calculated = max(USA Patent Expiry Date, first US FDA approval year + regulatory exclusivity years). The statute caveat (generic after selection) is deferred to the Impact round. |
| Q18 | 19 Nov | **Client: A (Q-04).** Show the selection timeline as its own step (IRA-ELIG-05, always Pass) between the spend and generic checks. |
| Q19 | 18 Nov | **Follow EVAP:** any Therapeutic Class except "None of the following" passes MFN-ELIG-05. No model-specific GLOBE/GUARD list check. |
| Q20 | 18 Nov · 23 Nov | First: Therapeutic Class per indication, pass if any indication is covered. **Superseded 23 Nov (Demo UI v11): one value per asset.** |
| Q21 | 18 Nov | MFN thresholds fixed ($100M Part B, $69M Part D), stored as parameters; MFN-ELIG-04 passes if spend is over the threshold in **any** of the 15 years. |
| Q22 | 18 Nov | No MFN model time limit for MVP; empty start/end year parameters stored. |
| Q23 | 18 Nov | MFN "in scope since" = **latest** of: first year spend > threshold, first non-orphan FDA approval year, first EU launch year (fallback: EU EMA approval year). |
| Q24 | 18 Nov | **Decided (you): not asked.** "Global launch (including US and EU)" covers the normal case; MFN launch region follows E-11. Known edge case: US plus a non-EU reference country (e.g. Japan) with no EU launch would be picked as "US only", so MFN Not met. If it comes up, handle it with a help note on Launch Markets. |
| Q25 | 19 Nov | **Client: A (Q-06).** Test the oncology and orphan triggers on every indication. Client asked for a clearer explanation of our reading (drafted 19 Nov); the decision stands unless they change it. |
| Q26 | 18 Nov | "Any new active substance from Jan 2030" trigger tested on **all** indications (changes with Q25 if EVAP revises). |
| Q27 | 18 Nov | Indication order: EU EMA Approval year, ties broken by EU MAA Submission (year + month), then input order. |
| Q28 | 18 Nov | Add a **"Not pursuing"** option to EU MAA Submission Timing and EU EMA Approval Timing. Not pursuing → indication skipped for JCA; no indication with an MAA → EU-GPL not in scope. |
| Q29 | 18 Nov | Keep "MAA ≥ Jan 2025" on the oncology/ATMP JCA trigger as a parameter. |
| Q30 | 18 Nov | Asset in JCA scope if **any** indication is; "in scope since" = EU MAA submission year of the earliest in-scope indication. Input sheet: tick JCA for EU MAA Submission Timing. |
| Q31 | 18 Nov | EU-GPL window set by the asset's **first** EU MAA (earliest across indications, ignoring "Not pursuing"). |
| Q32 | 18 Nov | EU-GPL windows inclusive: Dec 2026–Dec 2028 = Partially; ≥ Jan 2029 = Fully; MAA before Dec 2026 or not pursuing = Not in scope. |
| Q33 | 18 Nov | **No human review in eligibility; no "Pending" status.** Check: Pass / Not met / Not evaluated. JCA trigger: Triggers / Not triggered. Policy: In scope / Not in scope; EU-GPL: Partially / Fully / Not in scope. Reason tag for Launch Markets switch-off. Note: this differs from E-01 (EVAP confirmed a status set including Pending) → tell EVAP on the reply sheet. v10 banner "pending evidence remains a human-review decision" must change. |
| Q34 | 18 Nov | **You:** the drafted on-screen texts are final, with no client sign-off (§5, §6). |
| Q35 | 18 Nov | Evidence = framework document-level links (no section numbers) for MVP. |
| Q36 | 18 Nov | Phase of Development has no effect on eligibility. |
| Q37 | 18 Nov | **Pipeline only** for MVP: every asset is a new active substance with no existing EU/US approval. |
| Q38 | 18 Nov | JCA dates stored as **year-month** parameters (2025-01, 2028-01, 2030-01), matching the month-only MAA input; January counts as in scope. |
| Q39 | 18 Nov | Help text on the "Cell & gene therapy" modality option: "incl. cellular immunotherapies, cancer vaccines and other advanced therapies (ATMPs)". No new option. |
| Q40 | 18 Nov | **Deferred to the Impact round:** the MFN degree-of-impact questions (Medicare exposure, US vs ex-US value gap, US revenue > 50% of total) are not part of eligibility. Removed from the client workbook. |
| Q41 | 18 Nov | Framework wording **not shown** in the check detail panel; stored in the DB for the trace only. |
| Q42 | 18 Nov · 23 Nov | First: store the framework question and implications with each rule. **Superseded 23 Nov (D1):** not stored, because nothing reads them; the wording stays in the framework workbook. |
| Q43 | 18 Nov | MFN orphan exclusion (MFN-ELIG-07) applies to **both GLOBE and GUARD**. |
| Q44 | 18 Nov | Partly confirmed in the requirements workbook: E-14 thresholds "Confirmed" and E-15 class lists given, but "threshold check pending" comments remain on J8/J13/J20, and the model period was never asked (decided in Q22). **Decided (18 Nov): treat as final.** IRA $206,680,891 for 2026 (indexed; future years via Q12); MFN $100M Part B and $69M Part D, fixed. No Federal Register review. |
| Q45 | 18 Nov | EU-GPL dates stored as parameters; on final adoption, a developer script updates them, bumps the rule version, and assets are flagged for re-assessment. |
| Q46 | 18 Nov | **Deferred to the Impact round:** EU-GPL "Partially in scope" shows only the Part II Section C considerations. Removed from the client workbook. |
| Q47 | 18 Nov | **Our reply to EVAP (E-24) goes on a separate sheet in the same Excel.** Proposal: per indication, US revenue OR (population + share + duration) is required; launch timing stays optional only if the Q5 Year 1 fallback is accepted; "Not pursuing" option per Q28. |
| S1 | 23 Nov | **You: the seed is a one-time, manual load of the base data** (`eligibility seed data.sql`, the same file for both databases). A second run fails and changes nothing. Later changes are UPDATE scripts. The JSON rules file and loader were dropped. |
| V1 | 23 Nov | **You: align eligibility with Demo UI v11 and Input Fields 20261120:** launch category from per-indication countries (UK and Japan are neither US nor EU); generic year from patent expiry and exclusivity; Therapeutic Class per asset; renamed Mode of Administration (Medicare Coverage); v11 wording (Inclusion Trigger / Policy Exclusion / Not evaluated; "Inclusion – eligible since"; MFP eligibility / MFP application). Japan inputs captured only. |
| V2 | 23 Nov | **You:** in the generic year, "first US FDA approval year" = the earliest US FDA approval of **any** included indication. |
| V3 | 23 Nov | **You:** "Indicated in the Treatment of Cancer" (tagged US in the file) is required whenever the **EU** is launched, because only JCA uses it. |
| R2 | 25 Nov | **You (review §11):** keep user-entered/edited values on re-extraction; the new AI value is shown as a suggestion. |
| R3 | 25 Nov | **You (review §11):** an unresolved conflict (two values from the documents) blocks the run until the user chooses. |
| R4 | 25 Nov | **You (review §11):** "Confirm & run" accepts all values, AI-extracted ones included, whatever their confidence. |
| R5 | 25 Nov | **You (review §11):** quarter-only dates are stored as the first month of the quarter. |
| R7 | 25 Nov | **You (review §11):** IRA and MFN use only indications launched in the US; JCA and EU-GPL only those launched in an EU country. |
| R8 | 25 Nov | **You (review §11):** required inputs per indication: US inputs if it launches in the US, EU inputs if it launches in an EU country. |
| R9 | 25 Nov | **You (review §11):** new launch category "none" (no US, no EU launch): all four policies Not in scope. |
| R13 | 25 Nov | **You (review §11):** the asset-level WAC series starts at the asset's first US launch year. |
| R14 | 25 Nov | **You (review §11):** regulatory exclusivity rounded up to whole years in the generic year. |
| R18 | 25 Nov | **You (review §11):** "inputs changed" counts only the 20 eligibility inputs. |
| R20 | 25 Nov | **You (review §11):** Start New Assessment deletes the asset's eligibility results. |
| R21 | 25 Nov | **You (review §11):** saved scenarios store their own results (`scenario_id`) and are flagged by the same rules; unsaved what-ifs are not stored. |
| R22 | 25 Nov | **You (review §11):** the Impact page re-runs eligibility automatically when the results are flagged. |
| R24 | 25 Nov | **You (review §11):** anyone who can edit the asset (Admin, Editor, Collaborator) can run eligibility. |

### Client questions workbook (`Takeda PVO – Eligibility Open Questions v01.xlsx`)

Answered 19 Nov, with Q-05 changed on 20 Nov. All 8 input proposals were agreed.

| Client # | Question | Answer |
|---|---|---|
| Q-01a | Year 1 of US revenue | A: follow the forecast when provided (fallback in §4) |
| Q-01b | Treatment longer than 12 months | A: population = patients on treatment; cap at 12 months |
| Q-02 | IRA threshold for future years | **C: grow by 2.63% per year** (IRA output model) |
| Q-03 | IRA "In scope since" | A: spend of the year before selection; both conditions in the same year |
| Q-04 | Show the IRA timeline as a step | A: yes, own step |
| Q-05 | Inpatient Part B vs Part A | **B (changed 20 Nov): Part A, exclude for IRA.** You extended it to MFN on 23 Nov |
| Q-06 | JCA triggers on later indications | A: test every indication (asked for a clearer explanation) |

### Requirements workbook follow-ups used

E-01 combination rules · E-02 "In scope since" · E-03 spend summed across indications · E-04 texts · E-06 orphan input · E-07 spend formula, CPI-U indexing, alternate revenue formula · E-08 generic entry · E-09 timeline (84/132 months, 1 Feb), FDA/EMA approval Required, launch timing Optional · E-10 no other IRA exclusions · E-11 MFN launch region · E-12–E-16 MFN checks · E-17 Medicare only · NEW orphan exclusion for MFN · E-18–E-22 JCA triggers and order · E-23 EU-GPL windows · E-24 missing input blocks the tool · E-25 placeholder rule IDs.

## Appendix B. Where the demo differs from the agreed rules

Demo UI v10, mostly still true in v11:
1. Medicare population is always "Yes – 65+ heavy" (now Payer Mix > 0, text "Yes").
2. Spend is a single "Assumed annual Medicare spend" compared with a flat $200M (now yearly, indexed, year before selection).
3. IRA years = launch + 6/10 (now FDA approval + 84/132 months to 1 February). **Still true in v11.**
4. JCA oncology and 2030 triggers test only the first indication (now every indication).
5. JCA oncology also uses class / therapeutic-area fallbacks (now Indicated in the Treatment of Cancer only).
6. JCA dates use EU launch (now EU MAA submission).
7. JCA "new indication" = any indication after the first (now: an earlier indication is in scope).
8. EU-GPL windows are by year (now by month: Dec 2026 – Dec 2028 and from Jan 2029).
9. "In scope since" = US launch + 4 (now per policy, §1).
10. Inpatient treated as Part B and in scope (now Part A: Policy Exclusion for IRA and MFN).
11. MFN class check accepted any indication (now one asset value, v11).

Already fixed in v11: MFN orphan check (MFN-ELIG-07) · wording (Inclusion Trigger / Policy Exclusion / Not evaluated; "Inclusion – eligible since") · IRA timeline boxes "MFP eligibility" / "MFP application" · Launch Markets per indication · generic year from patent expiry and exclusivity · Therapeutic Class per asset.
