# Update 1 – IRA impact · developer handover

Takeda · 3 Dec 2026, revised 7 Dec 2026 · for the developer who built the eligibility page from the eligibility zip (25 Nov 2026)

**This is an update, not a new start.** The eligibility zip ("the base") stays valid. This update:
- adds the **IRA impact** calculation and its page;
- adds **past assessments**;
- makes a few **eligibility changes**;
- **renames the tool** to "Global Policy & Value Impact Tool".

**Revised 7 Dec 2026.** If you have the earlier copy, what changed is listed at the top of `CHANGELOG.md`: the Mode of Administration options (U1-04: no "Both Part B and Part D"; new "None of the above"), three new app-wide changes (U1-25 rules never editable in the app, U1-26 option-text matching, U1-27 read-only Rules Engine page) and §6 below (plasma-derived confirmed). Use this copy; the scripts and tests changed with it.

Each change has an ID (`U1-01`…`U1-27`, listed in `CHANGELOG.md`) and names the base section it replaces. Anything not mentioned stays as in the base. Update 2 (MFN impact) will follow the same pattern; its scripts continue the numbering from `002`.

**You need the base zip next to this one.** This folder does not repeat the base: the 20 base rules, the MFN / JCA / EU-GPL trees, the seed data, the access rules and the eligibility page design are only there. From the base you need:
- `HANDOVER.md`;
- `eligibility rules analysis.md` (its out-of-date sections are listed at the top of `2 eligibility changes.md`);
- `eligibility_schema.py`;
- `eligibility seed data.sql`;
- `init_db.py eligibility.patch`;
- `test_eligibility_schema.py`, `test_eligibility_postgres.sql`.

The base's `eligibility schema *.sql` are replaced by this update's copies.

**Names used here.**
- "`db/init_db.py`" is the app's database init script; its usage text calls it `structx_db\init_db.py`.
- "App root" is the folder that holds `users/` and `eligibility/`; `impact/` goes there too.
- "Base §x" is a section of the base `HANDOVER.md`; "base analysis §x" is a section of `eligibility rules analysis.md`.

**Read in this order:**
1. this file: what to do, in what order;
2. `CHANGELOG.md`: every change, one line each, with the base section it replaces;
3. the four sections, in dependency order:
   - `1 database/` (below, §3);
   - `2 eligibility changes.md`;
   - `3 impact engine/IMPACT_ENGINE.md`;
   - `4 ui.md`.

## Your to-do list (summary)

**1. Database** (§3)
- [ ] **Replace** `eligibility schema postgres.sql` and `eligibility schema sqlite.sql` in the app's `eligibility/` folder with the copies in `1 database/eligibility/` (U1-01).
- [ ] Copy `1 database/impact/` to a new app folder **`impact/`** (next to `eligibility/`).
- [ ] Apply `init_db.py update 1.patch` to `db/init_db.py` (on top of the eligibility patch).
- [ ] Follow the release order in `2 eligibility changes.md`. Start once (creates the new tables), then run `python db/init_db.py --apply-update-1` **once** per database. It prints `update 1: rule changes applied` and also maps the Mode of Administration texts in `input_option` / `input_value` and adds the option "None of the above".
- [ ] Tests:
  - `python test_impact_schema.py` (in `impact/`);
  - `test_impact_postgres.sql` on Lakebase;
  - both must pass.
- [ ] Same release, in code: the catalogue source (`structx/specs/inputs.json` via `testing/make_inputs.py`): new Mode of Administration texts and the option "None of the above" (U1-04), and the two competitor inputs (IMPACT_ENGINE.md §6); the CDP extraction spec: new texts, "None of the above" and the `month_assumed` marker (U1-09). The database rows are mapped by `--apply-update-1`.
- [ ] Document re-upload keeps a document a past assessment used (`replaced_at`, `2 eligibility changes.md` U1-13).

**2. Eligibility changes** (`2 eligibility changes.md`)
- [ ] Threshold keyed 2025 (U1-02); plasma-derived step 4 (U1-03); one calendar from the first US launch (U1-08).
- [ ] Low Confidence for assumed approval months (U1-09); run gate per forecast year (U1-10).
- [ ] Skip `calculation` rules in eligibility (U1-11); one run writes eligibility + impact (U1-12).
- [ ] Start New Assessment keeps a read-only snapshot (U1-13); audit `kept assessment` (U1-15).
- [ ] Rules are never written by the app (U1-25); option texts matched after normalising, with the configuration check (`503`) before every run (U1-26).

**3. Impact engine** (`3 impact engine/IMPACT_ENGINE.md`)
- [ ] IRA impact from IRA-IMP-01 (U1-16), `GET /assets/{asset}/impact`.
- [ ] Your engine passes all 24 cases in `ira test fixtures.json`.
- [ ] Competitor MFP timing (U1-17); Asset Value IRA bar and gross revenue (U1-18).

**4. UI** (`4 ui.md`)
- [ ] Rename (U1-19); Impact by Policy IRA (U1-20); Eligibility page IRA (U1-21); Inputs page (U1-22); Past assessments (U1-23); other demo v12 changes (U1-24); Rules Engine page read-only and role texts (U1-27).
- [ ] Check the table "Do not copy from the demo".

**5. Open** (§6): 2 items wait for the client; build their interim behaviour now. The notes under the table are decided.

---

## 1. What is in this folder

| File | Use |
|---|---|
| `HANDOVER.md` | This file |
| `CHANGELOG.md` | All changes (U1-01…U1-27), each with the base section it replaces; what is planned for Update 2 |
| `1 database/eligibility/eligibility schema postgres.sql`, `… sqlite.sql` | **Replacements** for the base files of the same name: `rule_kind` adds `calculation`; `eligibility_outdated` ignores calculation rules (lines marked `U1-01`). Everything else is identical |
| `1 database/impact/impact_schema.py` | Module for `db/init_db.py`: `ensure_schema(conn, postgres=…)` creates the impact tables (every start); `apply_update_1(conn, postgres=…)` runs `001` once |
| `1 database/impact/001 ira rules postgres.sql`, `… sqlite.sql` | One-time rule changes U1-01…U1-05: rule kind, threshold key, IRA-ELIG-07, Mode of Administration options (incl. "None of the above" on IRA-ELIG-02 and MFN-ELIG-03), IRA-IMP-01. 20 → 22 rules |
| `1 database/impact/001 app tables.sql` | One-time, both databases: the Mode of Administration texts in `input_option` and stored `input_value` rows, conflict lists included, plus the new option "None of the above"; correct also when a re-seed already added the new texts (U1-04); adds `document.replaced_at` (U1-13). Run by `--apply-update-1` in the same transaction |
| `1 database/impact/impact schema postgres.sql`, `… sqlite.sql` | `impact_result`, `impact_outdated`, `assessment`, `assessment_document`, read-only triggers (U1-06, U1-07). Safe on every start |
| `1 database/impact/test_impact_schema.py` | SQLite tests, loaded the way init_db does it → `ALL OK` |
| `1 database/impact/test_impact_postgres.sql` | PostgreSQL tests, everything rolled back, safe on a database with real assets (own ids 900101+) → every line `ok` |
| `1 database/init_db.py update 1.patch` | The change to `db/init_db.py`, on top of the eligibility patch (9 added lines, 1 changed) |
| `1 database/rules after update 1.sqlite` | `policy` and `policy_rule` after Update 1 (22 rules), to browse. The app does not use it |
| `2 eligibility changes.md` | Eligibility changes U1-02…U1-15, U1-25 and U1-26, with examples and tests |
| `3 impact engine/IMPACT_ENGINE.md` | The IRA impact specification (U1-16…U1-18) |
| `3 impact engine/ira_reference.py` | The IRA calculation as code (reference, standard library only): `python ira_reference.py` → `ALL CHECKS OK` |
| `3 impact engine/ira test fixtures.json` | 24 test cases (inputs, parameters, expected results) for your engine tests |
| `4 ui.md` | UI changes U1-19…U1-24 and U1-27, and what not to copy from the demo |
| `reference/Demo UI v12.html` | Clickable demo (illustrative data) |

---

## 2. How it fits together

```
Inputs page ── "Confirm & run" ──► POST /assets/{asset}/eligibility/run
                                    │ 1. access (base run-access rule) + run gate (now per forecast year, U1-10)
                                    │ 2. read inputs once → shared IRA calculation (+ Low Confidence, U1-09)
                                    │ 3. eligibility rules (no calculation rules) + IRA impact (IRA-IMP-01)
                                    │ 4. one transaction: 4 eligibility_result rows + 1 impact_result row (U1-12)
                                    ▼
Eligibility page ◄── GET …/eligibility  (+ eligibility_outdated)
Impact page      ◄── GET …/impact       (+ impact_outdated → "Re-calculation needed")
Asset Value      ◄── GET …/value       (IRA bar from impact_result; computed at read time)
Start New Assessment ──► (run if outdated and the gate passes) → assessment snapshot → clear inputs and results (U1-13)
Past assessments ◄── GET …/assessments, …/assessments/{id}  (read-only)
```

| Piece | Where | Who changes it |
|---|---|---|
| Rules: 21 eligibility rules + 1 calculation rule (IRA-IMP-01) | `policy_rule` (new kind `calculation`) | `001` once; later small UPDATE scripts (the trigger raises `version`) |
| Eligibility results | `eligibility_result` (unchanged) | the run |
| Impact results | `impact_result` (new) | the same run |
| "Re-assessment needed" / "Re-calculation needed" | views `eligibility_outdated` / `impact_outdated` | nobody: calculated on every query |
| Past assessments | `assessment`, `assessment_document` (new, read-only) | Start New Assessment only |

---

## 3. Step 1 – Database

Order matters: the eligibility schema files run on **every start**, and the old copies would put the old view back.

1. **Replace** the two eligibility schema files in the app's `eligibility/` folder with `1 database/eligibility/…`. Keep `eligibility_schema.py` and `eligibility seed data.sql` as they are: the base data is still loaded as before, and `001` updates it.
2. Copy everything in `1 database/impact/` into a new folder **`impact/`** at the app's root.
3. Apply `init_db.py update 1.patch` to `db/init_db.py` (`git apply "init_db.py update 1.patch"` from the app root, or by hand). It:
   - adds `impact/` to the import path;
   - calls `impact_schema.ensure_schema(...)` in `Store.__init__`, right after the eligibility call;
   - appends the impact tables to `--schema`, as written (not through `backend.translate_ddl`);
   - adds the flag `--apply-update-1`.
4. Run the update:
   - **Existing database** (eligibility already seeded): `python db/init_db.py --apply-update-1`. It prints `update 1: rule changes applied`; a second time it prints `already applied, nothing changed`.
   - **New database:** `python db/init_db.py --seed-eligibility --apply-update-1` (base data, then the update).
   - `--fresh` deletes the local SQLite file: run both flags again.
   - Lakebase: add `--databricks`. Try it on a copy of the Lakebase database first.
   - It refuses to run before the base data is loaded. It runs the rule changes and the option-text mapping in one transaction: on error nothing changes.
5. After `001`, every asset assessed before shows **"Re-assessment needed"**. This is intended: the IRA rules changed. The next run clears it.
6. Check:
   - `python test_impact_schema.py` (from `impact/`; it reads `../eligibility`, or the folder given as argument 1) prints `ALL OK`. It fails on purpose if the eligibility folder still holds the old schema files.
   - After the catalogue change (U1-04), run it again with `PVO_APP_DB=<path of a local app SQLite database>`. It then also checks that the rule parameters use the app's exact option texts.
   - On Lakebase or PostgreSQL, after `001`: `psql -v ON_ERROR_STOP=1 -f test_impact_postgres.sql`. Every line must start with `ok`. It runs in one transaction that is rolled back, uses its own rows (ids 900101+), and checks only those, so it is safe on a database with real assets. If an INSERT in its marked SETUP block fails on a NOT NULL column of your `asset` or `document` table, add that column there with any valid value.

Notes:
- **Base tests:**
  - `test_eligibility_schema.py` still passes with the replaced files; it builds its own in-memory base database.
  - `test_eligibility_postgres.sql` checks the **base** state (20 rules, version 1), so it fails on a database after `001`. Use `test_impact_postgres.sql` there.
- **SQLite foreign keys** must stay on for every connection (`PRAGMA foreign_keys = ON`). Without them, deleting an asset leaves its impact results and past assessments behind.
- **Past assessments are read-only in the database:** UPDATE is refused, and DELETE only happens when the asset row itself is deleted (one `DELETE FROM asset`, cascading). A document used by a past assessment cannot be deleted while the asset exists, so re-uploading into its slot marks it `replaced_at` instead (`2 eligibility changes.md` U1-13).
- **No secrets in these files.** Connections come from the app's existing settings.
- **Tested** on SQLite 3.50 and PostgreSQL 16.16, both as a new install and as an upgrade of a base-zip database. Re-run the PostgreSQL test on the Lakebase dev database before release; its version may differ.

### New and changed tables

| Table / view | Columns |
|---|---|
| `policy_rule` (changed) | `rule_kind` adds `calculation` (no `fail_text`) |
| `impact_result` (new) | `asset_id` · `scenario_id` · `policy_code` (unique together) · `status` (`calculated` / `not_in_scope`) · `lifetime_at_risk_usd` · `lifetime_pct` (0–1) · `summary` (JSON) · `by_year` (JSON: 15 items when calculated, `[]` when not in scope) · `rule_versions` (JSON) · `evaluated_at` |
| `impact_outdated` (new view) | `asset_id` · `scenario_id` · `policy_code` · `reason` |
| `assessment` (new) | `assessment_id` · `asset_id` · `label` (`assessed` / `data_only`) · `assessed_at` · `kept_at` · `kept_by` (user id) · `snapshot` (JSON: inputs, documents, eligibility, impact, rules) |
| `assessment_document` (new) | `assessment_id` · `document_id` |
| `document` (app table, changed) | adds `replaced_at` (null = current; set = replaced by a re-upload but kept for a past assessment) |

---

## 4. Testing checklist

- **Database:** `test_impact_schema.py` and `test_impact_postgres.sql` (both passing).
- **Engine:**
  - all 24 cases in `ira test fixtures.json` (money within $1);
  - the eligibility tests listed at the end of `2 eligibility changes.md`;
  - the base §8 tests: the base IRA pass case still holds.
- **Run:**
  - one run writes 4 eligibility rows + 1 impact row with the same `evaluated_at`;
  - an IRA-IMP-01 change flags only the impact result;
  - a user who may not run gets the banner, not a re-run.
- **Start New Assessment:**
  - snapshot kept with the right label;
  - inputs and results cleared;
  - the past assessment opens read-only;
  - another asset's assessment id returns 404;
  - deleting a used document is refused; re-uploading over it keeps it as replaced;
  - an invalid option or broken rule aborts it with nothing changed.
- **Rules and option texts:** no rule-writing route; a rule option missing from the catalogue → `503` before anything else; a stored text differing only in case, dashes or spaces still matches (U1-25, U1-26).
- **UI:**
  - the rename;
  - the "Do not copy from the demo" table (runway 10 not 11; % of US revenue).

To keep folders clean when running the Python files, use `PYTHONDONTWRITEBYTECODE=1`. The base `test_eligibility_schema.py` prints → and ·: on a Windows console run it with `PYTHONIOENCODING=utf-8`. The Update 1 files set UTF-8 themselves.

---

## 5. Not in this update

- **Update 2 (MFN impact):**
  - MFN launch rule (US plus any MFN reference country) and the "global launch" label;
  - MFN "eligible since";
  - the MFN impact calculation and tile.
- **Later:**
  - JCA and EU-GPL impact;
  - impact in Scenario Analysis (Update 1 shows the base only);
  - Recommendations (stay illustrative).

---

## 6. Still open – build as described

Both are with the client. Build the interim behaviour now; each change is small if the answer differs.

| Open item | Build now (interim) | If the answer differs |
|---|---|---|
| Which IRA "Considerations & mitigation strategies" to show | All 7 when IRA is in scope (as in v12) | Show each only when its trigger input is set (a display rule) |
| Asset Value gross revenue = US + ex-US, ex-US built per indication from population × share × duration × the average of entered country prices when not entered | As in IMPACT_ENGINE.md §7 | Change the ex-US build |

**Notes (decided; nothing to wait for):**
- **Full-price runway** = MFP year − Year 1, confirmed by the client.
- **IRA plasma-derived exclusion** (IRA-ELIG-07, step 4, U1-03) is confirmed in the client's final policy framework after legal review.
- **The client's own worked example** (a selected asset) gives the same selection year, MFP year, tier and at-risk revenue in `ira_reference.py`, to the cent.
- **Mode of Administration is the asset's primary coverage** (client): options Part A / Part B / Part D / "None of the above". There is no "Both Part B and Part D" option (U1-04).
- **Existing Year 1–15 data** of later indications is not shifted automatically; users re-check it after the one-time notice (U1-08).
- **Approval dates converted from a quarter before Update 1** carry no "assumed" marker, so they do not raise Low Confidence until re-extracted or edited (U1-09).
- **Ex-US list prices** cover the catalogue's 14 European reference countries; the average uses whichever have a price that year (IMPACT_ENGINE.md §7).
- **Rule IDs and version labels** (e.g. `IRA CMS v3.2`) stay placeholders, as agreed in the base.

All of this material is generated or reviewed by an assistant. Have a person review the code you build from it. Run the usual static analysis (SAST), dynamic tests (DAST), dependency scanning and access-control tests before production, in particular:
- object-level checks on the new `impact` and `assessments` routes;
- the "Edit User" permission rules on the server.
