# Changelog

Each handover after the eligibility page zip (25 Nov 2026, "the base") is an **update**. The base files are never edited: an update says which section it replaces and ships replacement or new files. IDs are `U<update>-<nn>`; they appear in file comments, tests and code so a change can be traced end to end.

"Base §x" = section x of the base zip's `HANDOVER.md`.

## Update 1 – IRA impact (3 Dec 2026, revised 7 Dec 2026)

**Revision of 7 Dec 2026** (replaces the copy sent earlier; everything else is unchanged):
- **U1-04 revised – Mode of Administration options.** The input is the asset's **primary** Medicare coverage, so:
  - "Both Medicare Part B and Part D" is **dropped** (it is not coming later): IRA-ELIG-02 no longer has `part_bd_options` / `part_bd_label`;
  - new 4th option **"None of the above"**: IRA-ELIG-02 and MFN-ELIG-03 get `none_options` and `none_fail_text` ("Excluded: no Medicare Part B or Part D coverage"); the coverage step is Not met and the policy is Not in scope;
  - `001 app tables.sql` adds the option to the catalogue; both test files check it.
  Same scripts, same rule versions (the new parameters are in the same `001` statements).
- **New: U1-25, U1-26, U1-27** (app-wide, all policies): rules are never editable in the app; option texts are matched after normalising (case, dashes, spaces) with a configuration check (`503`) at start-up and before every run; the Rules Engine page is read-only (`GET /rules`) and role texts drop "approve / publish rule changes". `ira_reference.py` uses the same matching; the fixtures have 2 new "text match" cases (24 in total).
- **HANDOVER.md §6:** the IRA plasma-derived exclusion (U1-03) is confirmed by the client; 2 open items remain.

### 1 Database

| ID | Change | Replaces | Where |
|---|---|---|---|
| U1-01 | `policy_rule.rule_kind` gets a 5th value, `calculation`: impact settings that compute, never pass or fail, so no fail text. `eligibility_outdated` ignores calculation rules when it looks for "rule added" | Base §3 table list (`rule_kind` values) | `1 database/eligibility/` (replacement schema files), `001` |
| U1-02 | IRA threshold keyed by **selection year 2025** (`{"2025": 206680891}`, was `{"2026": …}`). Same value, one growth step earlier: every threshold rises 2.63%, so some assets are selected a year later | Base §4.3 threshold line and its examples; base §3 "Changing a rule later" example | `001` |
| U1-03 | New IRA check **IRA-ELIG-07 "Not plasma-derived"** at step 4. IRA-ELIG-04 / 05 / 06 move to steps 5 / 6 / 7 (rule IDs unchanged). IRA now has 7 checks | Base §4.4 IRA tree (6 steps) | `001` |
| U1-04 | Mode of Administration options (the asset's **primary** coverage): the Part A / B / D texts change to the latest input catalogue wording, and a 4th option **"None of the above"** is added → IRA and MFN Not met at the coverage step ("Excluded: no Medicare Part B or Part D coverage"). No "Both Part B and Part D" option *(revised 7 Dec)* | Base §4.1 option-text example; base §7 first bullet ("Inpatient (Medicare Part A)") | `001 ira rules`, `001 app tables.sql`; catalogue source and extraction spec (code) |
| U1-05 | New calculation rule **IRA-IMP-01 "MFP price factor"** (step 8): monopoly tiers, ceilings, non-FAMP discount, "$0" texts | — (new) | `001` |
| U1-06 | New table `impact_result` and view `impact_outdated` ("Re-calculation needed") | — (new) | `impact schema *.sql` |
| U1-07 | New tables `assessment` and `assessment_document`: past assessments as read-only snapshots. App table `document` gets `replaced_at` (a re-upload keeps a document a past assessment used) | — (new) | `impact schema *.sql`, `001 app tables.sql` |

### 2 Eligibility changes

| ID | Change | Replaces |
|---|---|---|
| U1-08 | **One calendar per asset**: Year 1 of every Year 1–15 series = the asset's first US launch year | Base §4.3 "Revenue on the calendar" (each indication's own Year 1) |
| U1-09 | **Low Confidence** when an approval month is assumed (quarter or year only): run at both ends of the possible months; flag when the outcome differs. Never blocks | Base §4.2 `year_month` shape; base §7 quarter-date bullet (extended) |
| U1-10 | **Run gate per forecast year**: each included US indication needs revenue (or population + share + duration + WAC) for every year from its US launch to Year 15. Typed 0 is a value, blank is not | Base §5 run gate "conditional inputs"; base §4.2 "series null → 0"; base §9 assumption "blank year = 0" |
| U1-11 | The eligibility engine and `GET …/eligibility` skip `calculation` rules | Base §4.5 "one item per rule" (now: per check rule) |
| U1-12 | **One run** writes eligibility and impact together (one input read, one transaction, one `evaluated_at`) | Base §2 flow; base §4.5; base §5 routes |
| U1-13 | **Start New Assessment keeps** the current assessment as a read-only snapshot, then clears | Base §5 lifecycle ("deletes the results") |
| U1-14 | The 14 open eligibility decisions are answered: all as built (option A); two are extended by U1-08 / U1-09; the MFN launch items move to Update 2 | Base §9 "Waiting on the client" |
| U1-15 | Audit: `kept assessment` added; `ran eligibility` now also covers the impact result | Base §5 audit |
| U1-25 | **Rules are never editable in the app** (all policies): no screen, route, job or import writes `policy` / `policy_rule`; changes are admin UPDATE scripts; runtime role `SELECT` only (recommended) *(added 7 Dec)* | Base §3 "Changing a rule later" (made explicit) |
| U1-26 | **Option-text matching** (all policies): normalise both sides (NFKC, case, dashes, spaces); configuration check at start-up and before every run, `503` before `422` *(added 7 Dec)* | Base §4.1 "Compare exactly" |

### 3 Impact engine (new)

| ID | Change |
|---|---|
| U1-16 | IRA impact calculation: tier, MFP price factor, at-risk revenue by year and indication, lifetime $ and %, full-price runway, "$0" reason, caveats; `GET /assets/{asset}/impact` |
| U1-17 | Competitor MFP timing: two new optional competitor inputs; entered year wins, else an estimate; timeline marker only (no $) |
| U1-18 | Asset Value: IRA bar = lifetime at-risk revenue; gross revenue = US + ex-US (ex-US built when not entered) |

### 4 UI

| ID | Change |
|---|---|
| U1-19 | Tool renamed "Global Policy Value Optimizer" → **"Global Policy & Value Impact Tool"** (visible text only) |
| U1-20 | Impact by Policy: IRA tile, detail and timeline from `impact_result` |
| U1-21 | Eligibility page: IRA shows 7 steps; Low Confidence line |
| U1-22 | Inputs page: run-gate years, "Low Confidence – month assumed", new Mode of Administration options (incl. "None of the above"), two competitor inputs |
| U1-23 | Past assessments: list on Overview, read-only snapshot mode |
| U1-24 | Other demo v12 changes: Edit User (give access), competitor source "CI" |
| U1-27 | Rules Engine page read-only for every role, `GET /rules`; role texts without "approve / publish rule changes" *(added 7 Dec)* |

## Update 2 – MFN impact (planned)

Continues the numbering: scripts from `002`, IDs `U2-01`… Already known to belong there: the MFN launch rule (US plus any MFN reference country), the "global launch" label, MFN "eligible since", and the MFN impact calculation. Update 2 is MFN only: every IRA change, and the shared Mode of Administration options (U1-04), are in Update 1.
