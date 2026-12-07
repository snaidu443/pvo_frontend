# 3 · Impact engine – IRA (Update 1, new)

The Impact page answers, per policy: *if this asset is in scope, how much revenue is at risk, and when?* Update 1 builds **IRA** (US Medicare price negotiation). MFN comes in Update 2; JCA and EU-GPL impact later.

- Rule-based, no AI.
- Same inputs and the same shared IRA calculation as eligibility (U1-12): eligibility and impact can never disagree.
- Values that may change are parameters in `policy_rule.params`: IRA-IMP-01 (rule kind `calculation`) plus the IRA eligibility rules. They are versioned by the existing trigger.
- The logic is yours: one function per rule, as for eligibility. Refuse to run when a parameter is missing or the wrong type (fail closed, §10).

**Reference implementation:** `ira_reference.py` is this spec written as code.
- Standard library only, no database, not production code.
- `python ira_reference.py` runs all 24 test cases and prints the worked example (§8). It ends with `ALL CHECKS OK`.
- `python ira_reference.py --fixtures out.json` rewrites the fixture file.
- When this document and the reference code disagree, tell the authors. Until then, the reference code and fixtures win.

## 1. Flow

```
"Confirm & run" ──► access (can_edit on this asset) → run gate (U1-10) → one run (U1-12):
                    1. read inputs once (time = evaluated_at)
                    2. shared IRA calculation (§2), plus earliest/latest month when an approval month is assumed (§3 step 19)
                    3. eligibility rules → 4 eligibility_result rows (calculation rules skipped)
                    4. IRA impact (§3, IRA-IMP-01) → 1 impact_result row: calculated or not_in_scope
                    5. one transaction for 3 + 4
Impact page  ◄── GET /assets/{asset}/impact (§5)
Asset Value  ◄── GET /assets/{asset}/value (§7)
```

## 2. Shared IRA calculation (eligibility and impact)

"US indications" = included indications (`include = 1`) whose Launch Markets contain US (base §4.3). All money is USD.

| # | Step | Rule | Parameter (rule) |
|---|---|---|---|
| 1 | Indications | US indications only. None → IRA off before the rules, with the base launch tag (`EU-only launch` / `No US or EU launch`) | — |
| 2 | Calendar | Year 1 = the earliest, over US indications, of each one's US Launch Timing **year**, or its US FDA approval **year** when it has no launch entered. Year n = Year 1 + n − 1; last year = Year 1 + 14 (U1-08) | code (15 years, as base) |
| 3 | US revenue (indication, year) | Entered revenue for that year. If blank: min(duration months, 12) ÷ 12 × WAC(year) × population(year) × share(year) % ÷ 100. If still incomplete: 0. The run gate (U1-10) guarantees this only happens before the indication's launch | `duration_cap_months` 12 (IRA-ELIG-04) |
| 4 | Medicare spend | Per indication = revenue × Payer Mix % ÷ 100. Total per year = sum over US indications (**orphan ones included**) | — |
| 5 | Non-orphan | No US indication with FDA Orphan Drug Designation = "No" → not in scope (IRA-ELIG-03) | `non_orphan_value` |
| 6 | Plasma-derived | Therapeutic Modality in the list → not in scope (IRA-ELIG-07) | `excluded_modalities` |
| 7 | Clock year T | Earliest US FDA approval (year, month) among **non-orphan** US indications, + 84 months (modality = `small_molecule_value`) or + 132 months (all others). T = the resulting year if the resulting month is January or February, else the next year | `small_molecule_value`, `months_small_molecule`, `months_other`, `selection_month` 2 (IRA-ELIG-05) |
| 8 | Threshold(S) | `threshold_usd[k]` × (1 + `threshold_growth_rate`)^(S − k), with k = the latest key ≤ S. For S before the first key, use the first key (the exponent is negative) | `threshold_usd` {"2025": 206680891}, `threshold_growth_rate` 0.0263 (IRA-ELIG-04) |
| 9 | Selection year S | If T − 1 > last year → not in scope, "Selection year is outside the 15-year forecast". Else S = the first year from T up to last year + 1 with Medicare spend(S − 1) > threshold(S). Spend outside the 15 years = 0. **The test starts at T**: a crossing before T does not count. None → not in scope, "Medicare spend stays below the threshold" | `spend_year_offset` −1, `note_outside_forecast` (IRA-ELIG-04) |
| 10 | Timeline | Selection = Feb S · price publication = Nov S · MFP applies = Jan of A = S + 2 | `mfp_effective_offset_years` 2 (IRA-ELIG-05) |
| 11 | Generic year G | max(USA Patent Expiry year, F + ceil(exclusivity years)), F = the earliest US FDA approval **year among all US indications, orphan included**. G ≤ S → not in scope, "Generic entry {G} is on or before selection {S}" | IRA-ELIG-06 |

**Eligibility check order** (the 7 steps on the Eligibility page, U1-03), with the calculation step above that each one uses:

| Page step | Rule | Uses |
|---|---|---|
| 1 | IRA-ELIG-01 Medicare population (base) | — |
| 2 | IRA-ELIG-02 coverage: not Part A, not "None of the above" (base, U1-04) | — |
| 3 | IRA-ELIG-03 non-orphan | step 5 |
| 4 | IRA-ELIG-07 not plasma-derived | step 6 |
| 5 | IRA-ELIG-04 spend vs threshold | steps 2–4, 7–9 |
| 6 | IRA-ELIG-05 timeline | steps 7, 10 |
| 7 | IRA-ELIG-06 generic | step 11 |

Evaluate in this order. The first check that is Not met decides `reason` and `failed_rule` (§4). The checks after it are `not_evaluated` (base: "a Not met stops IRA and MFN; their remaining steps show Not evaluated").

## 3. IRA impact (only when IRA is in scope)

| # | Step | Rule | Parameter (IRA-IMP-01) |
|---|---|---|---|
| 12 | Years on market | Full years from F's approval (year, month) to 1 Jan of A: (A × 12 − (F_year × 12 + F_month − 1)) ÷ 12, rounded down | `tier_reference` "mfp_year_jan1" |
| 13 | Tier and ceiling | The first entry of `tiers` with years ≥ `min_years`: ≥ 16 → Long-monopoly 0.40 · ≥ 12 → Extended-monopoly 0.65 · else Short-monopoly 0.75 | `tiers` |
| 14 | MFP price factor | (1 − `non_famp_discount`) × ceiling → 0.32 / 0.52 / 0.60 | `non_famp_discount` 0.20 |
| 15 | At-risk revenue (indication, year) | Medicare spend(indication, year) × (1 − factor) when A ≤ year < G and the year is inside the 15 years; else 0. Gross revenue, no gross-to-net | — |
| 16 | Lifetime | $ = sum over years and indications. % = $ ÷ (sum of US revenue over the 15 years and all US indications); 0 when that sum is 0 | — |
| 17 | Full-price runway | A − Year 1 (calendar years sold at full price before the MFP applies) | — |
| 18 | "$0" reason | Only when in scope and lifetime $ = 0. The first that applies: G ≤ A → `zero_text_generic`; A > last year → `zero_text_window`; else → `zero_text_no_spend`. Placeholders `{generic_year}`, `{mfp_year}`, `{last_year}` | three texts |
| 19 | Low Confidence | If any US indication's approval month is assumed (U1-09), run steps 2–18 twice more: every assumed approval month set to the **first** month of its range, then every one set to the **last**. If any of `status`, `reason`, `clock_year`, `selection_year`, `mfp_year`, `tier` differs between those two runs → `low_confidence` (§4). The saved numbers are always from the stored-month run | — |

**IRA-IMP-01 parameters.** Validate them at load, as base §4.1, and refuse to run when one is missing or the wrong type:

| Key | Type | Value |
|---|---|---|
| `non_famp_discount` | number, 0 ≤ x < 1 | 0.20 |
| `tier_reference` | text; only `"mfp_year_jan1"` is defined (anything else → refuse) | `"mfp_year_jan1"` |
| `tiers` | non-empty list of `{"min_years": integer ≥ 0, "label": text, "ceiling": number 0–1}`, sorted by `min_years` descending, the last with `min_years` 0 | 16 / Long-monopoly / 0.40 · 12 / Extended-monopoly / 0.65 · 0 / Short-monopoly / 0.75 |
| `zero_text_generic`, `zero_text_window`, `zero_text_no_spend` | text with placeholders | see `001` |

Code constants (not parameters): the 15-year window, and the 4 caveat texts (§4).

## 4. Result row (`impact_result`, U1-06)

One row per asset × scenario × policy (IRA only in Update 1). It is replaced by every run, in the same transaction as eligibility, with the same `evaluated_at`.

| Column | When calculated | When not_in_scope |
|---|---|---|
| `status` | `calculated` | `not_in_scope` |
| `lifetime_at_risk_usd` | lifetime $, rounded to cents | NULL |
| `lifetime_pct` | fraction 0–1, rounded to 6 decimals (0.060234 = 6.0%) | NULL |
| `summary` | all keys below | the "always" keys |
| `by_year` | 15 items (below) | `[]` |
| `rule_versions` | **every** `policy_rule` row with `policy_code = 'IRA'` (all kinds, IRA-IMP-01 included), as `{rule_id: version}` at read time | **the same: every IRA rule**, even those the run did not reach. Otherwise the view's "rule added" check flags the row forever |
| `evaluated_at` | the run's read time | the same |

**`summary` keys.** Always present:

| Key | Content |
|---|---|
| `first_us_launch` | Year 1, or null without a US indication |
| `last_year` | Year 1 + 14, or null without a US indication |
| `approvals` | `[{"indication_id", "year", "month", "month_assumed"}]`, one per US indication, for the timeline |
| `clock_year` | T |
| `selection_year` | S |
| `publication_year` | = S |
| `mfp_year` | A |
| `generic_year` | G |
| `reason` | the failing rule's fail text, filled (null when calculated) |
| `failed_rule` | its rule ID, e.g. `"IRA-ELIG-06"` (null when calculated) |
| `low_confidence` | only when flagged; otherwise absent |

`clock_year`, `selection_year`, `publication_year`, `mfp_year` and `generic_year` are null when not reached.

Only when calculated:

| Key | Content |
|---|---|
| `years_since_approval` | step 12 |
| `tier` | the tier label |
| `ceiling` | e.g. 0.75 |
| `mfp_price_factor` | e.g. 0.6, rounded to 4 decimals |
| `full_price_runway_years` | step 17 |
| `zero_reason` | null unless the lifetime $ is 0 |
| `caveats` | always these 4 texts, in this order: "MFP effect only; 340B may already absorb part of it." · "Gross revenue, no gross-to-net." · "No commercial spillover." · "Competitor MFP risk is not in the $ (timeline marker only)." |

**`low_confidence`:**
```json
{"reason": "approval month assumed",
 "earliest_month": {"status": "in_scope", "reason": null, "clock_year": 2035, "selection_year": 2035, "mfp_year": 2037, "tier": "Short-monopoly"},
 "latest_month":   {"status": "in_scope", "reason": null, "clock_year": 2036, "selection_year": 2036, "mfp_year": 2038, "tier": "Short-monopoly"},
 "month_names": ["January", "March"]}
```
- `status` here is the eligibility status (`in_scope` / `not_in_scope`).
- `month_names` = full English month names of the first and last month of the `month_range` of **the assumed approval with the earliest stored date** (year, then month; ties → lowest indication `position`). It feeds only the display texts below ({first}, {last}); it is not in the fixtures and is not compared.
- The same object goes into `eligibility_result.computed.low_confidence` on the IRA row.

**Low Confidence text** (eligibility IRA card, Impact detail, tile tooltip). Take the **first** differing field in this order:

| Differing field | Text |
|---|---|
| `status` | "Low Confidence – approval month assumed: in scope if approved in {first}, not in scope if approved in {last} ({latest reason})", or the reverse |
| `selection_year` | "Low Confidence – approval month assumed: selection {early}, or {late} if approved in {last}" |
| `mfp_year` | "… MFP from Jan {early}, or Jan {late} if approved in {last}" |
| `tier` | "… {early tier}, or {late tier} if approved in {last}" |
| `clock_year` | "… clock year {early}, or {late} if approved in {last}" |
| `reason` | "… {early reason}, or {late reason} if approved in {last}" |

**`by_year` items** (calculated only), 15 items in calendar order. Money rounded to cents:
```json
{"year": 2038, "us_revenue": 661269965.52, "medicare_spend": 364507986.21, "threshold": 297263050.22,
 "at_risk": 145803194.48, "revenue_after_mfp": 515466771.04,
 "indications": [{"indication_id": 1, "us_revenue": 500000000.0, "medicare_spend": 300000000.0, "at_risk": 120000000.0},
                 {"indication_id": 2, "us_revenue": 161269965.52, "medicare_spend": 64507986.21, "at_risk": 25803194.48}]}
```
- `threshold` = threshold(year + 1): the threshold this year's spend is compared with.
- `revenue_after_mfp` = `us_revenue` − `at_risk`.

**Eligibility `computed` (IRA row).** Keep the base key names you built:
- `timeline_year` = T;
- `selection_year` = S;
- `mfp_application_year` = A;
- `spend_by_year`.

Add `first_us_launch`, `generic_year` and, when flagged, `low_confidence`.

## 5. API

All routes follow base §5:
- **Access:** an asset the user may not open → `404` (do not reveal that it exists). A visible asset the user may not edit, when editing is needed → `403`.
- **Never return another asset's rows:** the tables and views hold all assets.

**`GET /assets/{asset}/impact`** (anyone who may open the asset). Optional `?assessment={assessment_id}`: answer from that past assessment's snapshot instead of the live tables (same shape, `outdated` always `[]`, `competitors` computed from the snapshot's inputs, `policies` / `rules` from the snapshot). The assessment must belong to this asset, else `404`. Response for the worked example (illustrative ids):
```json
{"asset_id": 7,
 "outdated": [],
 "policies": [{"policy_code": "IRA", "policy_name": "Medicare price negotiation", "version_label": "IRA CMS v3.2", "sources": [{"title": "…", "url": "https://…"}]},
              "…MFN, JCA, EU-GPL rows, same keys…"],
 "eligibility": [{"policy_code": "IRA", "status": "in_scope", "in_scope_since": 2036, "reason_tag": null, "computed": {"timeline_year": 2036, "selection_year": 2036, "mfp_application_year": 2038, "first_us_launch": 2028, "generic_year": 2041}}],
 "results": [{"policy_code": "IRA", "status": "calculated", "lifetime_at_risk_usd": 446955093.83, "lifetime_pct": 0.060234,
              "summary": {"first_us_launch": 2028, "last_year": 2042, "clock_year": 2036, "selection_year": 2036, "publication_year": 2036,
                          "mfp_year": 2038, "generic_year": 2041, "years_since_approval": 9, "tier": "Short-monopoly", "ceiling": 0.75,
                          "mfp_price_factor": 0.6, "full_price_runway_years": 10, "zero_reason": null, "reason": null, "failed_rule": null,
                          "approvals": [{"indication_id": 1, "year": 2028, "month": 3, "month_assumed": false},
                                        {"indication_id": 2, "year": 2031, "month": 1, "month_assumed": false}],
                          "caveats": ["…4 texts…"]},
              "by_year": ["…15 items…"], "rule_versions": {"IRA-ELIG-01": 1, "…": 1, "IRA-IMP-01": 1}, "evaluated_at": "2026-12-03T10:00:00+00:00"}],
 "rules": [{"rule_id": "IRA-IMP-01", "pass_text": "{tier} ({years} years since first approval) · ceiling {ceiling}% of non-FAMP · MFP price factor {factor}"}],
 "competitors": [{"indication_id": 1, "competitor": "Competitor A", "negotiation_year": 2037, "mfp_year": 2039, "label": "estimated – earliest"},
                 {"indication_id": 1, "competitor": "Competitor B", "negotiation_year": null, "mfp_year": null, "label": "not provided"}]}
```
- `policies` = all 4 `policy` rows (the tiles show all four). `eligibility` = the 4 base `eligibility_result` rows. `results` = the `impact_result` rows (IRA only in Update 1), all columns, `rule_versions` included. The run response's `impact` (2 eligibility changes.md U1-12) has exactly this row shape.
- `rules` = the calculation rules (`rule_kind = 'calculation'`; Update 1: IRA-IMP-01) with `rule_id` and `pass_text`, for the tier line.
- `competitors` = one item per competitor of every **included** indication, "not provided" ones included, ordered by indication `position`, then competitor name.
- `outdated` = `[{"policy_code", "reason"}]` from `impact_outdated` for `scenario_id` NULL, **plus** `{"policy_code": "IRA", "reason": "not calculated yet"}` when the asset has base `eligibility_result` rows but no IRA `impact_result` row (assets last run before Update 1; the view cannot see a missing row). Empty → current. Reasons:
  - every `eligibility_outdated` reason of the asset, **for any policy**. This is intended: one run recomputes everything, so an MFN or JCA rule change also re-runs the IRA result;
  - `rule changed` / `rule removed` (a rule in `rule_versions`);
  - `rule added` (a **calculation** rule of the policy missing from `rule_versions`, i.e. one added after the run; an added eligibility rule arrives through `eligibility_outdated` above);
  - `eligibility re-run` (the eligibility row is newer, or gone).
- `results` is empty (`[]`) when the asset was never run (and `outdated` is then `[]` too: the tile says "Not yet assessed").
- The "Not in scope" reason to show: `eligibility.reason_tag` when set (launch switch-off: no US indication, §2 step 1; then every `summary` key is null, `approvals` is `[]`), else `results[].summary.reason`.
- `competitors` is computed at read time (§6) from the competitor inputs. It is never stored.

**Automatic re-run (U1-12).** When `outdated` is not empty and the user may run on this asset (base §5 access rule), the page calls `POST /assets/{asset}/eligibility/run` **once** per page open:
- `200` → reload;
- `422` → show "Re-calculation needed – {reason}" with the gate list, and do not retry.

Users who may not run see only the banner. The server never re-runs inside a GET.

## 6. Competitor MFP timing (U1-17; input catalogue, no $)

**Two new optional inputs** in the input catalogue. The app re-seeds `input` / `input_option` from `structx/specs/inputs.json` on every start (upsert by `id`; inputs not listed are **deleted**), so add them there, never by SQL. `inputs.json` is written by `testing/make_inputs.py` from the input workbook, which does not have them: append them in `make_inputs.py` so a re-export keeps them.

Copy every attribute of `competitor_expected_mfp_negotiation_timing` (section `competitor`, level `indication`, category, screen `inputs`, tab `competitors`, geography `US`, source `manual`, no `spec` / `field`, `required` 0, policies `["IRA"]`), except:

| Attribute | `competitor_therapeutic_modality` | `competitor_year_of_first_non_orphan_us_approval` |
|---|---|---|
| `name` | Therapeutic Modality | Year of First Non-Orphan US Approval |
| `kind` | `select` | `year` (an integer, like `competitor_expected_mfp_negotiation_timing`) |
| options | the 4 options of `therapeutic_modality`, same texts and order | — (1900–2100) |
| `expected` | the 4 option texts, comma-separated | Whole number (year) |
| `source_text` | Manual | Manual |
| `explanation` | Select the competitor's modality. Used with its first non-orphan US approval year to estimate its earliest MFP negotiation when Expected MFP Negotiation Timing is blank | Year the competitor's first non-orphan indication was approved by the FDA. Used to estimate its earliest MFP negotiation when Expected MFP Negotiation Timing is blank |
| `workbook_row` | null (not in the workbook) | null |
| place | directly after Expected MFP Negotiation Timing on the Competitors tab | directly after Therapeutic Modality |

One value per indication and competitor (`input_value.competitor` = the competitor name, like the other competitor inputs). They are not among the eligibility inputs, so they never flag "Re-assessment needed", and they never block a run.

**Per competitor of each indication:**

| Case | Label | Negotiation year |
|---|---|---|
| "Expected MFP Negotiation Timing" is filled | "entered" | that year |
| otherwise, both new inputs are filled | "estimated – earliest" | approval year + 7 (modality = IRA-ELIG-05 `small_molecule_value`) or + 11 (others) |
| otherwise | "not provided" | none |

- The 7 and 11 years = IRA-ELIG-05 `months_small_molecule` / `months_other` ÷ 12. They are not a separate parameter.
- MFP year = negotiation year + 2 (`mfp_effective_offset_years`).
- Reference: `competitor_mfp()`. Example: Biologic (other) approved 2026, nothing entered → negotiation 2037 (estimated – earliest), MFP 2039.
- Shown on the Competitors tab (next to the entered field) and as markers on the IRA timeline. Never in the $ figure.

## 7. Asset Value (U1-18)

**`GET /assets/{asset}/value`** (anyone who may open the asset). It is computed at read time and never stored: its ex-US and competitor inputs do not flag "outdated", so a stored copy could go stale unnoticed. Optional `?assessment={assessment_id}`: compute it from that snapshot's inputs and impact row (same rules as GET impact).

```json
{"years": [2028, 2029, "…", 2042],
 "us_revenue": [50000000.0, "…15 numbers…"], "ex_us_revenue": [null, null, null, 70000000.0, "…15 numbers or null…"],
 "gross_revenue_usd": 7550000000.0,
 "first_us_launch": 2028,
 "bars": [{"policy_code": "IRA", "usd": -446955093.83, "source": "impact_result", "outdated": false},
          {"policy_code": "MFN", "illustrative": true}, {"policy_code": "JCA", "illustrative": true}, {"policy_code": "EU-GPL", "illustrative": true}],
 "notes": ["Ex-US revenue not available for 2028–2030"]}
```
(Illustrative numbers: the shape matters, not the totals.)

- **No calendar** (no US indication and no EU Launch Timing): `years` `[]`, `us_revenue` / `ex_us_revenue` `[]`, `gross_revenue_usd` 0, `first_us_launch` null, note "No launch year entered".
- **IRA bar** = −`lifetime_at_risk_usd` of the base result. 0 when not in scope; absent when never run. `"outdated": true` when GET impact would return a non-empty `outdated` (the UI shows the bar with the "Re-calculation needed" chip).
- `first_us_launch` = Year 1 by the U1-08 rule from the **current** inputs (null without a US indication); the Inputs page shows it as "Year 1 = …" (4 ui.md U1-22).
- **US revenue** = §2 step 3 per year, summed over US indications.
- **Gross revenue** = sum of 15 years of US + ex-US. This is a working assumption, awaiting client confirmation (HANDOVER §6).
- **Ex-US revenue**, per year, on the same calendar (Year 1 = first US launch; without a US indication, the earliest EU Launch Timing year). The ex-US revenue, population and market share inputs are **per indication** (catalogue level `indication`); the ex-US list prices are per asset. For each year, sum over the **included** indications whose Launch Markets contain at least one country other than US:
  1. the indication's entered `expected_ex_us_yoy_revenue_year_1_15` for that year; else
  2. built: min(D, 12) ÷ 12 × population (`size_of_ex_us_yoy_addressable_population_year_1_15`) × share % ÷ 100 (`expected_ex_us_yoy_market_share_year_1_15`) × P, where:
     - D = that indication's own `average_treatment_duration`;
     - P = the simple average of that year's non-null prices in `expected_yoy_ex_us_list_pricing_opportunity_year_1_15` (asset level), stored as `{country: [15 values]}`; the country keys are that input's `input_option` texts (the catalogue's 14 European reference countries). Ignore any other key;
  3. else the indication adds nothing that year.

  A year where no indication has a value (entered or built) is null (counted as 0) and listed in `notes` as "Ex-US revenue not available for {years}". If every year is null → `ex_us_revenue` all null and the note "Ex-US revenue not available".

  Example, one year: Indication 1 entered $50.0M; Indication 2 built 20,000 patients × 10% × 12/12 × average($30k, $40k, $35k) = $70.0M → ex-US $120.0M.
- **MFN, JCA, EU-GPL bars, the Mitigated / Downside toggles and the Recommendations bar** stay illustrative (labelled "Illustrative") until their updates. The base-case IRA bar is real.
- The IRA % on the Impact page is of **US** revenue (§3 step 16), not of gross.

## 8. Worked example (`ira_reference.py`)

The asset is a small molecule with patent expiry 2041 and 5 years of exclusivity. It has two indications:

| | Indication 1 | Indication 2 |
|---|---|---|
| Orphan | No | Yes |
| US approval | Mar 2028 | Jan 2031 |
| US launch | 2028 | 2031 |
| Payer Mix | 60% | 40% |
| Revenue | entered: $50M, 120, 200, 280, 340, 380, 410, 440, 460, 480, 500, 510, 520, 530, 540M | built from: 10,000 patients a year; share 5, 10, 15, then 20% from 2034; WAC $60,000 × 1.03^(n−1); 18-month treatment (capped at 12); blank 2028–2030 |

| Step | Result |
|---|---|
| Calendar | Year 1 = 2028 → 2028–2042 |
| Clock | Mar 2028 + 84 months = Mar 2035 → after February → T = 2036 |
| Spend vs threshold | First crossing 2033 ($269.7M > $261.1M), but the test starts at T: spend 2035 $323.0M > threshold(2036) $275.0M → **S = 2036** |
| Timeline | publication Nov 2036 · MFP Jan 2038 |
| Generic | max(2041, 2028 + 5) = 2041 → after S → in scope |
| Tier | Mar 2028 → 1 Jan 2038 = 9 full years → Short-monopoly, ceiling 75% → factor 0.60 → 40% of Medicare spend at risk |
| At-risk | 2038 $145.8M · 2039 $149.0M · 2040 $152.2M · 2041 onward $0 (generic) |
| Lifetime | **$447.0M** ($446,955,093.83), 6.0% (0.060234) of 15-year US revenue · full-price runway 10 years |

## 9. Tests: `ira test fixtures.json`

**File layout:**
- top level: `params` (the parameter values, flat), `money_tolerance_usd` (1), `absent_means`, `cases`;
- each case: `name`, `input`, `expected`. `expected` holds only the keys to compare. `null` in `expected` means the key must be absent or null.

**Cases (24):**
1. worked example
2. clock: Feb vs Mar approval (2 cases)
3. test starts at T (crosses early, below later → not in scope)
4. selection outside the forecast
5. generic = S (not in scope)
6. generic S + 1 (in scope, $0)
7. MFP after the forecast ($0)
8. no Medicare spend once the MFP applies ($0)
9. tier at 11 / 12 / 15 / 16 years, and a February approval
10. revenue entered and built in one series
11. all orphan
12. orphan spend counted
13. Year 1 from approval when no launch is entered, and an indication without a launch counting with its approval year (2 cases)
14. plasma-derived
15. assumed month Q1 (flag) and Q3 (no flag)
16. text match (U1-26): "biologic - plasma-derived" is excluded; " small  MOLECULE " gets the small-molecule clock (2 cases)

**Inputs → app data.** To run a case through your real engine, build an asset like this:

| Fixture `input` | App data |
|---|---|
| `modality` | `therapeutic_modality` (asset) |
| `wac` (15 USD) | `expected_yoy_wac_pricing_opportunity_year_1_15` (asset series) |
| `patent_expiry_year` | `usa_patent_expiry_date` (year) |
| `exclusivity_years` | `usa_end_of_regulatory_exclusivity_period` (number) |
| `indications[i]` | indication row, `position` = i + 1, `include` = 1, `indication_id` = your id (expected keys use names, not ids) |
| `us_launched` true / false | `launch_markets` = `["US"]` / `["Germany"]` |
| `orphan` true / false | `fda_orphan_drug_designation` = "Yes" / "No" |
| `approval` [y, m] | `us_fda_approval_timing` = `{"year": y, "month": m}` |
| `approval_month_range` [a, b] | same value + `"month_assumed": true, "month_range": [a, b]` |
| `launch_year` | `us_launch_timing` = `{"year": launch_year, "month": 1}`; null → no value |
| `payer_mix_pct` | `payer_mix_medicare` |
| `revenue` / `population` / `share_pct` (15, null = blank) | `expected_usa_yoy_revenue_year_1_15` / `size_of_usa_yoy_addressable_population_year_1_15` / `expected_usa_yoy_market_share_year_1_15` |
| `duration_months` | `average_treatment_duration` |
| (not in the fixture) | Mode of Administration = the Part B option text; all other inputs as needed to pass the run gate. The fixtures assume IRA-ELIG-01 and -02 pass |

**Expected → app results:**

| Fixture `expected` | App result |
|---|---|
| `status` `in_scope` / `not_in_scope` | IRA `eligibility_result.status`; `impact_result.status` = `calculated` / `not_in_scope` |
| `reason`, `failed_rule` | `summary.reason`, `summary.failed_rule` (and the failing check's `display_text`) |
| `clock_year`, `selection_year`, `mfp_year`, `generic_year`, `first_us_launch` | `summary` keys of the same name (eligibility: `timeline_year`, `mfp_application_year`) |
| `years_since_approval`, `tier`, `ceiling`, `full_price_runway_years`, `zero_reason` | `summary` keys of the same name |
| `lifetime_at_risk` | `lifetime_at_risk_usd` |
| `us_revenue_by_year` `{year: usd}` | `by_year[i].us_revenue` where `by_year[i].year` = year |
| `low_confidence` | `summary.low_confidence` (compare `earliest_month` / `latest_month` keys given) |

**Parameters → `policy_rule`:**

| Fixture `params` | `policy_rule` |
|---|---|
| `threshold_usd` (string keys), `threshold_growth_rate`, `spend_year_offset`, `duration_cap_months` | IRA-ELIG-04 |
| `excluded_modalities` | IRA-ELIG-07 |
| `small_molecule_value`, `months_*`, `selection_month`, `mfp_effective_offset_years` | IRA-ELIG-05 |
| `non_famp_discount`, `zero_text_*` | IRA-IMP-01 |
| `tiers` as `[min_years, label, ceiling]` | IRA-IMP-01 `tiers` as objects |
| `window_years` | code constant (15) |

Also checked in the reference code: the 12-month cap; at-risk stops at generic; the run gate (`missing_years`); competitor timing (`competitor_mfp`). The reference does not cover IRA-ELIG-01 (Medicare population) or IRA-ELIG-02 (Part A); the base tests cover those.

## 10. Errors (run and read routes)

| Case | Response | Notes |
|---|---|---|
| Run gate fails | `422 {"missing": [...]}` | base §5 + U1-10 |
| An input value is not a known option (e.g. an old Mode of Administration text, U1-04) | `422 {"invalid": [{"input_id", "indication_id", "value", "reason": "not a recognised option"}]}` | Inputs page shows it like a missing input. Fail closed: never map it to a guess |
| A rule parameter is missing or the wrong type, or names an option text the catalogue does not have (U1-26) | `503 {"error": "rules configuration invalid", "rule_id": "IRA-IMP-01", "key": "tiers"}` | Logged without input values. Nothing is written. Operations must fix the rule; users see "The calculation rules are being updated – try again later" |
| No access | `404` / `403` | as above |
