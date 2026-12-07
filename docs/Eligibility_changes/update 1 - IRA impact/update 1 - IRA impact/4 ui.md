# 4 · UI changes (Update 1)

Reference: `reference/Demo UI v12.html`, the clickable demo. Open it in a browser; it uses illustrative data only and has no backend. Where this file and the demo differ, **this file wins** (see "Do not copy from the demo" at the end).

**Everywhere in this update:**
- **Money:** US dollars in millions with one decimal, always: "$310.0M", "−$447.0M". Percent with one decimal: "6.0%".
- **Visuals:** reuse the app's existing chip, badge and banner components (as the base eligibility page). No new styles are needed; the demo shows where each one goes.
- **Server values:** the UI never recomputes engine values. Year 1, competitor years, Asset Value and all IRA figures come from the API (GET impact, GET value).

## U1-19 · Tool rename

"Global Policy Value Optimizer" (short "PVO") → **"Global Policy & Value Impact Tool"**.

- Change **visible text only**:
  - browser `<title>` ("Global Policy & Value Impact Tool | Takeda");
  - sidebar brand, in both layouts; it may wrap to two lines;
  - the page eyebrows ("Global Policy & Value Impact Tool · …");
  - the intro text ("The Global Policy & Value Impact Tool brings asset assumptions, …").
- Search your own code for "Value Optimizer" and "PVO" in visible places too: login page, e-mails, exports and file names, chatbot greeting, web manifest, error pages.
- **Keep** internal identifiers unchanged: `pvo-…` ids and classes, storage keys, database, table and environment names, URLs.
- The demo file still shows the old name.

## U1-20 · Impact by Policy – IRA

Data from `GET /assets/{asset}/impact` (IMPACT_ENGINE.md §5; the result keys are in §4).

- **Tile:** "REVENUE IMPACT −$447.0M" when calculated. Otherwise:
  - "Not in scope" and the eligibility reason;
  - "$0" and the zero reason;
  - "Not yet assessed" when there is no result.

  Add a "Low Confidence" badge when `summary.low_confidence` is present.
- **Detail:**
  - MFP eligibility (Feb S), price publication (Nov S), MFP application (Jan S+2);
  - full-price runway;
  - revenue impact $ and % of US revenue;
  - the tier line;
  - the zero reason when relevant;
  - the Low Confidence line with both outcomes;
  - the four caveats.
- **Timeline** (month + year as in v12):
  - US approvals at their month/year;
  - selection, publication, MFP;
  - generic entry (year);
  - competitor MFP markers labelled "entered" or "estimated – earliest" (U1-17).
- **Banner** "Re-calculation needed – {reason}" when `impact_outdated` has a row. Users who may run (base §5 access rule) get an automatic re-run if the run gate passes (U1-12); everyone else sees the banner.
- **Considerations & mitigation strategies:** as in v12, show all 7 IRA questions when IRA is in scope (open item, HANDOVER §6). Their wording and table layout are in the demo's `IRA_CONSIDERATIONS` constant and `iraConsiderationsTable()`; use the text as-is.
- **Low Confidence wording:** IMPACT_ENGINE.md §4 (one rule for the tile tooltip, detail line and eligibility card).
- MFN, JCA and EU-GPL tiles keep the demo's illustrative content until their updates; label them "Illustrative".

## U1-21 · Eligibility page – IRA

- 7 numbered steps; IRA-ELIG-07 "Not plasma-derived" is step 4 (U1-03). The Check detail panel shows the rule ID as before.
- "None of the above" fails step 2 (IRA) and the MFN coverage step with "Excluded: no Medicare Part B or Part D coverage" (U1-04); the IRA tile then shows "Not in scope" with that reason.
- Low Confidence line on the IRA card when `computed.low_confidence` is present: "Low Confidence – approval month assumed: selection 2035, or 2036 if approved in March".
- IRA-IMP-01 is not shown here.

## U1-22 · Inputs page

- **Run gate list** (U1-10): missing years per indication, e.g. "Indication 1: US revenue 2036–2042".
- **Year-month entry** (US FDA approval and the other `year_month` inputs): year, plus a precision choice "Month" / "Quarter" / "Year only".
  - Month → `{"year", "month"}`.
  - Quarter Q1–Q4 → first month of the quarter, `month_assumed` true, `month_range` = its 3 months.
  - Year only → month 1, `month_assumed` true, `month_range` [1, 12].
  - Choosing a month clears the flag.
  - Show **"Low Confidence – month assumed"** next to such a value (U1-09). Extracted values show it the same way.
- **Mode of Administration** (the asset's primary coverage, U1-04): the three new Part A / B / D texts plus **"None of the above"**, in that order. No "Both Part B and Part D" option. Help text: "Input the primary mode of administration and expected Medicare coverage type".
- **Competitors tab**: two new optional fields per competitor, "Therapeutic Modality" and "Year of First Non-Orphan US Approval", directly after "Expected MFP Negotiation Timing" (IMPACT_ENGINE.md §6). When the timing is not entered, show next to it the derived year and its label from GET impact `competitors` (e.g. "2037 · estimated – earliest"); "not provided" shows nothing. Re-fetch after a competitor value is saved.
- Series stay labelled "Year 1–15". Year 1 is now the asset's first US launch year (U1-08).
  - Show it once above the series: "Year 1 = 2028 (first US launch)", from GET value `first_us_launch` (computed by the server from the **current** inputs). Re-fetch after a launch or approval value is saved.
  - `first_us_launch` null: "Year 1 = first US launch (not entered yet)".
- **Existing-data notice** (U1-08; the rule that decides when it shows is in 2 eligibility changes.md U1-08): a banner above the series, "Year 1–15 now starts at the asset's first US launch for every indication – please re-check the values of: {indication names}". It disappears by itself once those values are re-saved.

## U1-23 · Past assessments

As in v12, with the database behind it (U1-07, U1-13):

- **Asset row action "View Past Assessments"** (as in the demo) opens the list: one row per kept assessment, with:
  - kept date;
  - label "Assessed" / "Data only – not assessed";
  - kept by (display name);
  - an **Open** link.

  Visible to everyone who may open the asset.
- **Open** shows the normal asset pages from the snapshot in **read-only mode**:
  - banner "Past assessment · {date} · read-only", with "Back to current";
  - every edit, run, upload and scenario control is disabled;
  - the page data comes from `snapshot` (2 eligibility changes.md U1-13), never from the live tables. For the values the server computes at read time (Asset Value, competitor markers, Year 1), call GET impact and GET value with `?assessment={id}`. Input labels and options come from the live catalogue. Documents are listed from `snapshot.documents`.
- **API:** 2 eligibility changes.md U1-13 (`GET /assets/{asset}/assessments`, `…/assessments/{id}`, `POST /assets/{asset}/assessments`).
- **Start New Assessment:** no "keep?" prompt; the current assessment is always kept. The dialog text: "The current assessment will be kept under Past Assessments. The new assessment starts with blank inputs; the asset name and uploaded documents stay." On `422 invalid` or `503` the dialog shows the error and nothing changes (U1-13).

## U1-24 · Other demo v12 changes (since the base zip's v11 reference)

- **Overview "Edit User"** (was "Add User"):
  - a searchable checklist of app users **without** access to this asset; add several at once; button "Give access";
  - current users with access are listed read-only (no remove here);
  - each user's role (`user.role_code`) is shown read-only; roles change only on User Management;
  - **No e-mail invites anywhere.** New people join the app only when an Admin adds them on User Management (which adds them to the app's Entra ID group). Edit User only gives existing app users access to this asset; it never creates a user or sends an invite.
  - **Permissions: the app's existing ones, not the demo's.** This is a second entry point to the access grant User Management already has; reuse that code path and its checks:
    - a caller with `can_manage_users` (Admin) may give access to any user;
    - a caller with `can_manage_collaborators` (Editor) may give access only to **Collaborators**, and only on assets where the app already lets them manage collaborators' access;
    - anyone else: the button is hidden and the API returns `403`.
  - **Who can be added:** an existing app user with status `active` or `pending` (added but not signed in yet; not `inactive`); no `user_asset` row for this asset yet; not role `admin` (Admins open every asset already); allowed for the caller as above.
  - **API, list:** `GET /assets/{asset}/users/candidates` → `200 {"users": [{"user_id", "name", "role_code", "status"}]}`: exactly the users the caller may add, sorted by `name`.
  - **API, give:** `POST /assets/{asset}/users` with `{"user_ids": [5, 9]}` → `200 {"users": [{"user_id", "name", "role_code"}]}`, the asset's users with access after the change.
    - Each id is checked against the same rules; one id that is not allowed → `422 {"invalid": [{"user_id", "reason"}]}`, nothing written.
    - Writes one `user_asset` row per user (`user_id`, `asset_id`, `granted_by` = caller, `granted_at` = now), in one transaction.
    - **Audit:** `gave access` (2 eligibility changes.md U1-15).

  Enforce all of this on the server, not only in the UI.
- Asset Value (U1-18, IMPACT_ENGINE.md §7): the IRA bar is real in the base case. The Mitigated / Downside toggles, the MFN / JCA / EU-GPL bars and the Recommendations bar stay illustrative and labelled "Illustrative".
- **Indications tab, Source column:** "CDP" for indication and phase; "CI" (with a confidence dot) for competitor names found by CI. Competitors typed or renamed by the user show no dot.

## U1-27 · Rules Engine page read-only; role texts *(added 7 Dec 2026)*

- The Rules Engine page is a **read-only catalogue** for every role (`2 eligibility changes.md` U1-25): policy cards, rule list, parameters; no edit, approve, publish, import or delete controls; no draft state.
- **API:** `GET /rules` → `200 {"policies": [{"policy_code", "name", "version_label"}], "rules": [{"rule_id", "policy_code", "step", "rule_name", "rule_kind", "version", "pass_text", "fail_text", "params"}]}`, ordered by policy and step. Read-only; no other method on `/rules`. Access: the same users who see the Rules Engine page today (it holds no asset data). Never cache it client-side across a rule script: re-fetch on page open.
- **Parameters display:** one line per key, value as stored (lists comma-separated, money with `$` and thousands separators, rates as %).
- Role descriptions (User Management, role picker, help) contain no "approve / publish rule changes" or "edit rules". Use the demo v13 role texts.
- The server has no rule-writing route (U1-25). Hiding buttons alone is not enough.

## Do not copy from the demo

| Demo v12 does | Build instead |
|---|---|
| Full-price runway = MFP year − launch + 1 | MFP year − Year 1 (no + 1): 2038 − 2028 = **10** |
| IRA % of gross (US + ex-US) revenue | % of **US** 15-year revenue |
| Timeline label "FDA approval" placed at the launch year | Approval markers at the approval month/year; launch shown separately |
| Year logic from earlier demos (each indication's own Year 1) | One calendar (U1-08) |
| Fixed illustrative numbers and "ILLUSTRATIVE" tags on IRA | Real results from `impact_result`; keep "Illustrative" only on content not built yet |
| Start New Assessment dialog: "you will continue from Data Submission with the existing inputs" | The new assessment starts with **blank inputs**; asset name and documents stay (U1-13, dialog text in U1-23) |
| Old tool name "Global Policy Value Optimizer" | "Global Policy & Value Impact Tool" (U1-19) |
| Any control that looks like it changes a rule or parameter | None: rules are read-only (U1-25, U1-27) |
