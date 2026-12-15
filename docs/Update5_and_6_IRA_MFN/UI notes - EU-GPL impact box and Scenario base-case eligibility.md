# UI notes – EU-GPL "Impact" box and Scenario "base-case eligibility" (change-log rows #141 and #146)

Two small, read-only UI additions. Both only display results the eligibility engine already produces (base eligibility package, `eligibility_result`); **no new calculation, table or API field is needed.** Screenshots (demo, synthetic asset): `141 EU-GPL impact box.png`, `146 Scenario base-case eligibility.png`.

Also note: row #145 (Asset Value Impact – "EU market protection" bar as a third card when EU-GPL is in scope) is **held for the EU-GPL update and is not to be built now.**

---

## 1. EU-GPL panel – "IMPACT" box (#141)

### What the user sees
- A small read-only box at the **top of the EU-GPL policy panel** on Impact by Policy (above the EU market protection content), width about 260 px, same look as the other metric boxes (small caps label, large value).
- Label: `IMPACT`.
- Value (exactly one of):
  - `Fully in scope` – EU-GPL tier is **full** (earliest EU MAA from Jan 2029);
  - `Partially in scope` – EU-GPL tier is **partial** (earliest EU MAA Dec 2026 to Dec 2028).
- **No box** in every other state: EU-GPL not in scope, asset not yet assessed / no result, or a re-assessment pending with no stored result. Do not show a placeholder or "Not in scope" text in the box; the panel follows its existing not-in-scope behaviour.

### Data source
- Table `eligibility_result`, row `asset_id = :asset AND scenario_id IS NULL AND policy_code = 'EU-GPL'`:
  - `status = 'in_scope'` and `tier = 'partial'` → "Partially in scope";
  - `status = 'in_scope'` and `tier = 'full'` → "Fully in scope";
  - anything else (`not_in_scope`, no row) → no box.
- These fields exist in the base eligibility package (HANDOVER §3 data model; tier rules §4.4: partial for 2026-12 ≤ earliest EU MAA ≤ 2028-12, full for ≥ 2029-01). Nothing new to add to the API; if the Impact page does not already receive the EU-GPL `eligibility_result` row, add `status` and `tier` for EU-GPL to the existing Impact/eligibility response.
- The text is the same partial/full distinction as the EU-GPL chip on the Eligibility page ("partially eligible since {year}" / "fully eligible since {year}"); the box simply states the tier.

### Behaviour
- Read-only; no input, tooltip or link needed.
- Refresh: reads the stored result, so it changes only after eligibility is re-run (same rules as the Eligibility page: re-run when flagged outdated, Start New Assessment clears results). Do not recalculate in the UI.
- Past assessments: show whatever the stored result says; no back-filling.
- Saved scenarios: not applicable (the panel shows the asset's own result, `scenario_id IS NULL`).

### Do not copy from the demo
- The demo panel around the box is labelled "EU-GPL PREVIEW / ILLUSTRATIVE" and shows a fixed "11 years" EU market protection bar. Those are demo placeholders for content that is not part of this change; the box itself is real, derived data.
- The demo gets the tier from its own in-page evaluation function; use the stored `eligibility_result` instead.

---

## 2. Scenario Analysis – "Policy eligibility in the base case" (#146)

### What the user sees
- On the Scenario Analysis page the **base-case column** (left) gets a block **directly under the "Net lifetime value" row and above the revenue chart**, titled `Policy eligibility in the base case` (small centered grey title bar).
- The scenario column (right) already has the same block titled `Policy eligibility under this scenario`, in the same position, so the two can be compared side by side. (If the scenario block does not exist in your build yet, build both; the base-case block is the new requirement.)
- The block is a 2 × 2 grid of four tiles in the fixed order **IRA, MFN, JCA, EU-GPL**. Each tile = policy code + status text:
  - in scope: `Inclusion – eligible since {year}` (IRA, MFN, JCA); `Inclusion – partially eligible since {year}` or `Inclusion – fully eligible since {year}` (EU-GPL);
  - otherwise: `Not in scope`.
- In-scope tiles are tinted (light red/pink as in the demo); not-in-scope tiles are neutral. Not assessed: if the asset has no eligibility results, do not render the block (the page already requires an assessed asset).

### Data source
- Base-case tiles: `eligibility_result` rows with `asset_id = :asset AND scenario_id IS NULL`, one per `policy_code`: `status`, `tier` (EU-GPL), `in_scope_since` (year). Status text is built exactly like the chips on the Eligibility page (HANDOVER §6), so reuse that helper.
- Scenario tiles (right column): the same fields for the scenario. For a **saved scenario** read rows with its `scenario_id`; for an **unsaved scenario being tested**, calculate with the scenario's inputs and show the result without storing it (HANDOVER: unsaved scenarios are calculated only, never stored).
- All fields exist in the base eligibility package; no new field is required.

### Behaviour
- Read-only.
- Base-case tiles do not change while the user edits scenario variables; only the scenario column moves (e.g. changing U.S. or EU launch timing changes the scenario's "eligible since" years; the base case keeps the asset's own years). This is the point of the block: compare base vs scenario eligibility.
- Refresh: base-case tiles follow the stored asset result (re-run rules as on the Eligibility page); scenario tiles follow the scenario's own result.

### Do not copy from the demo
- The demo does not run the engine for the scenario: it takes the base "eligible since" year and **shifts it by the difference in launch timing** (U.S. shift for IRA and MFN, EU shift for JCA and EU-GPL). That is a demo shortcut. In the real app the scenario column must come from the eligibility engine run with the scenario's inputs (status and tier can change, not only the year).
- The demo computes eligibility in the browser each time the page renders; use stored/calculated results from the API.

---

## Acceptance checks
1. EU-GPL asset with earliest EU MAA in 2027 → box "Partially in scope"; MAA in 2030 → "Fully in scope"; MAA before Dec 2026 or none → no box.
2. Scenario page, no changes made: base-case and scenario blocks show identical tiles.
3. Change the scenario's EU launch timing so the EU MAA moves from 2027 to 2030: scenario EU-GPL tile changes from partially to fully eligible; base-case tile unchanged.
4. Not-in-scope policy (e.g. US-only launch → JCA and EU-GPL) shows `Not in scope` in both blocks.
