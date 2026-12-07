"""IRA reference calculation (shared by Eligibility and Impact) – the design spec written as code.
Used for the worked example and test cases in IMPACT_ENGINE.md and to write the test fixtures.
Not production code: no database, no validation of user input. Standard library only.
Run:   py ira_reference.py                      (runs every test case, prints the worked example, ALL CHECKS OK)
       py ira_reference.py --fixtures out.json  (also writes the cases as JSON fixtures for the app's engine tests)
"""
import json
import re
import sys
import unicodedata
from dataclasses import dataclass, field, asdict, replace
from math import ceil


def norm(t):
    """U1-26 option-text matching: NFKC, case-insensitive, any dash → "-", spaces trimmed and collapsed."""
    t = unicodedata.normalize("NFKC", str(t)).casefold()
    t = re.sub(r"[‐‑‒–—―−]", "-", t)
    return re.sub(r"\s+", " ", t).strip()


def is_in(value, options):
    return norm(value) in {norm(o) for o in options}

# Parameters (in the app these come from policy_rule.params; values as decided 1–3 Dec 2026)
P = {
    "threshold_usd": {2025: 206_680_891},     # by SELECTION year (= $206.68M on 2024 spend)       IRA-ELIG-04
    "threshold_growth_rate": 0.0263,
    "spend_year_offset": -1,                  # spend of the year before selection
    "duration_cap_months": 12,
    "excluded_modalities": ["Biologic – plasma-derived"],                                       # IRA-ELIG-07
    "small_molecule_value": "Small molecule",                                                   # IRA-ELIG-05
    "months_small_molecule": 84, "months_other": 132,
    "selection_month": 2,                     # 1 Feb
    "mfp_effective_offset_years": 2,
    "window_years": 15,
    "non_famp_discount": 0.20,                                                                  # IRA-IMP-01
    "tiers": [(16, "Long-monopoly", 0.40), (12, "Extended-monopoly", 0.65), (0, "Short-monopoly", 0.75)],
    "zero_text_generic": "Generic / biosimilar entry ({generic_year}) before MFP applies (Jan {mfp_year})",        # IRA-IMP-01
    "zero_text_window": "MFP applies (Jan {mfp_year}) after the 15-year forecast (ends {last_year})",
    "zero_text_no_spend": "No Medicare spend from MFP application (Jan {mfp_year}) to generic / biosimilar entry ({generic_year})",
}
M = 1e6


@dataclass
class Indication:
    name: str
    us_launched: bool
    orphan: bool                    # FDA orphan drug designation = Yes
    approval: tuple                 # US FDA approval (year, month); quarter → its first month, year only → January
    launch_year: int | None         # US launch timing year (None = blank)
    payer_mix_pct: float            # Payer Mix (% Medicare), 0–100
    revenue: list = field(default_factory=lambda: [None] * 15)       # USD, Year 1 = asset's first US launch year (U1-08)
    population: list = field(default_factory=lambda: [None] * 15)
    share_pct: list = field(default_factory=lambda: [None] * 15)
    duration_months: float | None = None
    approval_month_range: tuple | None = None   # U1-09: (first, last) possible month when the month is assumed; None = known


@dataclass
class Asset:
    modality: str                   # Therapeutic Modality option text
    wac: list                       # USD per patient-year, Years 1–15 (asset level)
    patent_expiry_year: int
    exclusivity_years: float
    indications: list


def threshold(sel_year, p=P):
    keys = [y for y in p["threshold_usd"] if y <= sel_year] or [min(p["threshold_usd"])]
    base = max(keys)
    return p["threshold_usd"][base] * (1 + p["threshold_growth_rate"]) ** (sel_year - base)


def us_indications(a):
    return [i for i in a.indications if i.us_launched]


def first_year(a):
    """U1-08: one calendar per asset. Year 1 = the earliest, over US indications, of each one's US launch year,
    or its US approval year when no launch is entered (the client model's rule)."""
    return min(i.launch_year or i.approval[0] for i in us_indications(a))


def missing_years(a, p=P):
    """U1-10 run gate: every year from the indication's US launch year to Year 15 needs revenue, or population +
    share + duration + WAC. Earlier years may be blank (= 0). Returns [(indication, [calendar years])]; empty = pass."""
    us = us_indications(a)
    if not us:
        return []
    y0, out = first_year(a), []
    for i in us:
        start = max(0, (i.launch_year or i.approval[0]) - y0)
        miss = [y0 + k for k in range(start, p["window_years"]) if i.revenue[k] is None
                and None in (i.population[k], i.share_pct[k], i.duration_months, a.wac[k])]
        if miss:
            out.append((i.name, miss))
    return out


def calculate(a: Asset, p=P):
    us = us_indications(a)
    # reason = the failing rule's fail text, placeholders filled, exactly as stored in policy_rule; failed_rule = its rule_id
    out = {"status": "not_in_scope", "reason": None, "failed_rule": None}
    if not us:                                   # launch switch-off: the app shows eligibility.reason_tag; reason and failed_rule stay None
        return out
    y0 = first_year(a)
    years = list(range(y0, y0 + p["window_years"]))
    last = years[-1]

    def revenue(i, k):                                                          # k = 0..14; blank = 0 only before launch (U1-10 run gate)
        if i.revenue[k] is not None:
            return i.revenue[k]
        if None in (i.population[k], i.share_pct[k], i.duration_months, a.wac[k]):
            return 0.0
        return min(i.duration_months, p["duration_cap_months"]) / 12 * a.wac[k] * i.population[k] * i.share_pct[k] / 100

    rev = {i.name: [revenue(i, k) for k in range(15)] for i in us}
    spend_ind = {i.name: [r * i.payer_mix_pct / 100 for r in rev[i.name]] for i in us}
    spend = {y: sum(spend_ind[n][k] for n in spend_ind) for k, y in enumerate(years)}
    out.update(first_us_launch=y0, window=(y0, last), spend_by_year=spend)

    non_orphan = [i for i in us if not i.orphan]                                 # IRA-ELIG-03
    if not non_orphan:
        out.update(reason="All indications are FDA orphan-designated", failed_rule="IRA-ELIG-03"); return out
    if is_in(a.modality, p["excluded_modalities"]):                              # IRA-ELIG-07 (step 4, U1-03; U1-26 matching)
        out.update(reason=f"Excluded: {a.modality}", failed_rule="IRA-ELIG-07"); return out
    cy, cm = min(i.approval for i in non_orphan)                                 # clock start
    small = norm(a.modality) == norm(p["small_molecule_value"])
    total = cy * 12 + (cm - 1) + (p["months_small_molecule"] if small else p["months_other"])
    ty, tm = divmod(total, 12)
    T = ty if tm + 1 <= p["selection_month"] else ty + 1                         # month counts (selection 1 Feb)
    out["clock_year"] = T
    if T + p["spend_year_offset"] > last:
        out.update(reason="Selection year is outside the 15-year forecast", failed_rule="IRA-ELIG-04"); return out   # note_outside_forecast
    S = next((s for s in range(T, last - p["spend_year_offset"] + 1)
              if spend.get(s + p["spend_year_offset"], 0) > threshold(s, p)), None)   # re-check from the clock year
    if S is None:
        out.update(reason="Medicare spend stays below the threshold", failed_rule="IRA-ELIG-04"); return out
    first_approval = min(i.approval for i in us)
    G = max(a.patent_expiry_year, first_approval[0] + ceil(a.exclusivity_years))
    A = S + p["mfp_effective_offset_years"]
    out.update(selection_year=S, publication_year=S, mfp_year=A, generic_year=G,
               threshold_at_selection=threshold(S, p), spend_tested=spend[S + p["spend_year_offset"]])
    if G <= S:
        out.update(reason=f"Generic entry {G} is on or before selection {S}", failed_rule="IRA-ELIG-06"); return out
    out["status"] = "in_scope"

    # ---- impact (IRA-IMP-01)
    full_years = (A * 12 - (first_approval[0] * 12 + first_approval[1] - 1)) // 12   # to 1 Jan of the MFP year
    _, tier, ceiling = next(t for t in p["tiers"] if full_years >= t[0])
    factor = (1 - p["non_famp_discount"]) * ceiling
    at_risk = {n: [s * (1 - factor) if A <= y < G else 0.0 for s, y in zip(spend_ind[n], years)] for n in spend_ind}
    us_rev = [sum(rev[n][k] for n in rev) for k in range(15)]
    risk = [sum(at_risk[n][k] for n in at_risk) for k in range(15)]
    lifetime = sum(risk)
    out.update(years_since_approval=full_years, tier=tier, ceiling=ceiling, mfp_price_factor=factor,
               at_risk_by_year=dict(zip(years, risk)), us_revenue_by_year=dict(zip(years, us_rev)),
               at_risk_by_indication={n: dict(zip(years, v)) for n, v in at_risk.items()},
               lifetime_at_risk=lifetime, lifetime_pct=lifetime / sum(us_rev) if sum(us_rev) else 0.0,
               full_price_runway_years=A - y0,
               zero_reason=None if lifetime else                                 # first matching text wins
               p["zero_text_generic" if G <= A else "zero_text_window" if A > last else "zero_text_no_spend"]
               .format(generic_year=G, mfp_year=A, last_year=last))
    return out


OUTCOME = ("status", "reason", "clock_year", "selection_year", "mfp_year", "tier")


def assess(a: Asset, p=P):
    """U1-09 Low Confidence: run with the stored month; if any approval month is assumed, also run with the earliest and latest
    possible months. Different outcome → low_confidence with both. Never blocks."""
    r = calculate(a, p)
    if not any(i.approval_month_range for i in a.indications):
        return r

    def at(end):
        return replace(a, indications=[replace(i, approval=(i.approval[0], i.approval_month_range[end]))
                                       if i.approval_month_range else i for i in a.indications])
    lo, hi = calculate(at(0), p), calculate(at(1), p)
    if any(lo.get(k) != hi.get(k) for k in OUTCOME):
        r["low_confidence"] = {"reason": "approval month assumed",
                               "earliest_month": {k: lo.get(k) for k in OUTCOME},
                               "latest_month": {k: hi.get(k) for k in OUTCOME}}
    return r


def competitor_mfp(entered_year=None, modality=None, first_non_orphan_approval_year=None, p=P):
    """U1-17: typed year wins; else estimate approval + 7 / + 11 (earliest); else not provided. MFP applies + 2.
    The 7 / 11 years are IRA-ELIG-05's months_small_molecule / months_other ÷ 12 (no separate parameter)."""
    if entered_year:
        return {"negotiation_year": entered_year, "mfp_year": entered_year + p["mfp_effective_offset_years"], "label": "entered"}
    if modality and first_non_orphan_approval_year:
        months = p["months_small_molecule"] if norm(modality) == norm(p["small_molecule_value"]) else p["months_other"]
        n = first_non_orphan_approval_year + months // 12
        return {"negotiation_year": n, "mfp_year": n + p["mfp_effective_offset_years"], "label": "estimated – earliest"}
    return {"negotiation_year": None, "mfp_year": None, "label": "not provided"}


# ---------------------------------------------------------------- worked example and test cases
def example():
    ind1 = Indication("Indication 1", True, False, (2028, 3), 2028, 60,
                      revenue=[x * M for x in (50, 120, 200, 280, 340, 380, 410, 440, 460, 480, 500, 510, 520, 530, 540)])
    ind2 = Indication("Indication 2", True, True, (2031, 1), 2031, 40,
                      population=[None] * 3 + [10_000] * 12, share_pct=[None] * 3 + [5, 10, 15, 20, 20, 20, 20, 20, 20, 20, 20, 20],
                      duration_months=18)
    return Asset("Small molecule", wac=[60_000 * 1.03 ** k for k in range(15)],
                 patent_expiry_year=2041, exclusivity_years=5, indications=[ind1, ind2])


def single(approval=(2028, 3), launch=2028, flat=1000, payer=60, modality="Small molecule", patent=2045, extra=(), **kw):
    """One non-orphan US indication with flat revenue ($M), plus optional extra indications."""
    ind = Indication("Indication 1", True, False, approval, launch, payer, revenue=[flat * M] * 15, **kw)
    return Asset(modality, wac=[60_000] * 15, patent_expiry_year=patent, exclusivity_years=5, indications=[ind, *extra])


def orphan(approval, launch=None, flat=0):
    return Indication("Orphan", True, True, approval, launch, 60, revenue=[flat * M] * 15)


def cases():
    """(name, asset, expected subset of assess()) – becomes the fixture file. Money in USD, compare within $1."""
    mixed = single()
    mixed.indications[0].revenue[4] = None                                       # 2032 built from population × share
    mixed.indications[0].population[4], mixed.indications[0].share_pct[4], mixed.indications[0].duration_months = 50_000, 10, 6
    late = Indication("Indication 2", True, False, (2030, 3), 2030, 60, revenue=[1000 * M] * 15)
    stops = single(patent=2045)
    stops.indications[0].revenue[10:] = [0.0] * 5                               # typed 0 from the MFP year 2038 on
    return [
        ("worked example", example(),
         {"status": "in_scope", "clock_year": 2036, "selection_year": 2036, "mfp_year": 2038, "generic_year": 2041,
          "years_since_approval": 9, "tier": "Short-monopoly", "full_price_runway_years": 10, "lifetime_at_risk": 446_955_093.83}),
        ("clock: Feb approval counts in the earlier cycle", single(approval=(2028, 2)), {"clock_year": 2035, "selection_year": 2035}),
        ("clock: Mar approval moves to the next cycle", single(approval=(2028, 3)), {"clock_year": 2036, "selection_year": 2036}),
        ("re-check: crosses early, below from the clock year on", single(flat=450),
         {"status": "not_in_scope", "reason": "Medicare spend stays below the threshold", "failed_rule": "IRA-ELIG-04"}),
        ("selection outside the 15-year forecast",
         single(approval=(2033, 3), launch=2033, modality="Biologic (other)", extra=[orphan((2028, 3), 2028)]),
         {"status": "not_in_scope", "clock_year": 2045, "reason": "Selection year is outside the 15-year forecast", "failed_rule": "IRA-ELIG-04"}),
        ("generic in the selection year → not in scope", single(patent=2036),
         {"status": "not_in_scope", "generic_year": 2036, "reason": "Generic entry 2036 is on or before selection 2036", "failed_rule": "IRA-ELIG-06"}),
        ("generic the year after selection → in scope, $0", single(patent=2037),
         {"status": "in_scope", "lifetime_at_risk": 0.0, "zero_reason": "Generic / biosimilar entry (2037) before MFP applies (Jan 2038)"}),
        ("MFP after the forecast → in scope, $0",
         replace(single(modality="Biologic (other)", patent=2050), indications=[orphan((2028, 3), 2028, 10), late]),
         {"status": "in_scope", "selection_year": 2042, "mfp_year": 2044, "lifetime_at_risk": 0.0,
          "zero_reason": "MFP applies (Jan 2044) after the 15-year forecast (ends 2042)"}),
        ("no Medicare spend once the MFP applies → in scope, $0", stops,
         {"status": "in_scope", "mfp_year": 2038, "lifetime_at_risk": 0.0,
          "zero_reason": "No Medicare spend from MFP application (Jan 2038) to generic / biosimilar entry (2045)"}),
        ("tier: 11 years → Short", single(extra=[orphan((2027, 1))]), {"years_since_approval": 11, "tier": "Short-monopoly"}),
        ("tier: 12 years → Extended", single(extra=[orphan((2026, 1))]), {"years_since_approval": 12, "tier": "Extended-monopoly"}),
        ("tier: 15 years → Extended", single(extra=[orphan((2023, 1))]), {"years_since_approval": 15, "tier": "Extended-monopoly"}),
        ("tier: 16 years → Long", single(extra=[orphan((2022, 1))]), {"years_since_approval": 16, "tier": "Long-monopoly", "ceiling": 0.40}),
        ("tier: month counts (Feb 2022 → 15 full years)", single(extra=[orphan((2022, 2))]), {"years_since_approval": 15}),
        ("revenue entered and built in the same series", mixed,
         {"us_revenue_by_year": {2031: 1000 * M, 2032: 6 / 12 * 60_000 * 50_000 * 0.10}}),
        ("all indications orphan", replace(single(), indications=[orphan((2028, 3), 2028, 1000)]),
         {"status": "not_in_scope", "reason": "All indications are FDA orphan-designated", "failed_rule": "IRA-ELIG-03"}),
        ("orphan spend counts towards the threshold", single(flat=100, extra=[orphan((2028, 3), 2028, 900)]),
         {"status": "in_scope", "selection_year": 2036}),
        ("Year 1 from approval when no launch entered", single(launch=None), {"first_us_launch": 2028}),
        ("Year 1: an indication without a launch counts with its approval year",
         single(approval=(2029, 3), launch=2030, extra=[Indication("Indication 2", True, False, (2028, 6), None, 60, revenue=[0.0] * 15)]),
         {"first_us_launch": 2028}),
        ("plasma-derived → not in scope (IRA-ELIG-07)", single(modality="Biologic – plasma-derived"),
         {"status": "not_in_scope", "reason": "Excluded: Biologic – plasma-derived", "failed_rule": "IRA-ELIG-07"}),
        ("text match: 'biologic - plasma-derived' (case, hyphen) is excluded (U1-26)", single(modality="biologic - plasma-derived"),
         {"status": "not_in_scope", "reason": "Excluded: biologic - plasma-derived", "failed_rule": "IRA-ELIG-07"}),
        ("text match: ' small  MOLECULE ' gets the small-molecule clock (U1-26)", single(modality=" small  MOLECULE "),
         {"status": "in_scope", "clock_year": 2036}),
        ("assumed month: Q1 date → Low Confidence", single(approval=(2028, 1), approval_month_range=(1, 3)),
         {"clock_year": 2035, "low_confidence": {"reason": "approval month assumed",
          "earliest_month": {"clock_year": 2035, "selection_year": 2035}, "latest_month": {"clock_year": 2036, "selection_year": 2036}}}),
        ("assumed month: Q3 date → no flag", single(approval=(2028, 7), approval_month_range=(7, 9)),
         {"clock_year": 2036, "low_confidence": None}),
    ]


def matches(got, exp, path=""):
    if isinstance(exp, dict):
        for k, v in exp.items():
            g = got.get(k) if isinstance(got, dict) else None
            if v is None:
                assert g is None, f"{path}{k}: expected absent, got {g!r}"
            else:
                matches(g, v, f"{path}{k}.")
    elif isinstance(exp, float):
        assert got is not None and abs(got - exp) < 1, f"{path}: {got} != {exp}"
    else:
        assert got == exp, f"{path}: {got!r} != {exp!r}"


def checks():
    for name, a, exp in cases():
        matches(assess(a), exp)
        print("ok   ", name)
    # 12-month cap: worked example Indication 2 uses 12 of its 18 months
    r = assess(example())
    assert abs(r["us_revenue_by_year"][2031] - (280 * M + 12 / 12 * 60_000 * 1.03 ** 3 * 10_000 * 0.05)) < 1
    assert [y for y, v in r["at_risk_by_year"].items() if v] == [2038, 2039, 2040] and abs(r["mfp_price_factor"] - 0.60) < 1e-12
    print("ok    12-month cap; at-risk 2038–2040, stops at generic 2041; factor 0.60")
    # U1-10 run gate
    a = example()
    assert missing_years(a) == []                                               # Indication 2 blank before its 2031 launch: fine
    a.indications[0].revenue[8:] = [None] * 7
    assert missing_years(a) == [("Indication 1", list(range(2036, 2043)))]
    a.indications[0].revenue[8] = 0.0                                           # a typed 0 is a value
    assert missing_years(a) == [("Indication 1", list(range(2037, 2043)))]
    print("ok    run gate (U1-10): blank years listed, pre-launch blanks and typed 0 accepted")
    # U1-17 competitor timing
    assert competitor_mfp(2035, "Biologic (other)", 2026) == {"negotiation_year": 2035, "mfp_year": 2037, "label": "entered"}
    assert competitor_mfp(None, "Biologic (other)", 2026) == {"negotiation_year": 2037, "mfp_year": 2039, "label": "estimated – earliest"}
    assert competitor_mfp(None, "Small molecule", 2026)["negotiation_year"] == 2033
    assert competitor_mfp(None, None, 2026)["label"] == "not provided"
    print("ok    competitor MFP timing (U1-17): entered wins, else +7 / +11, else not provided")
    return r


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")                                   # case names use → (Windows consoles)
    r = checks()
    for y in range(2028, 2043):
        print(y, f"spend {r['spend_by_year'][y] / M:8.1f}M  thr(sel {y + 1}) {threshold(y + 1) / M:6.1f}M  "
                 f"US rev {r['us_revenue_by_year'][y] / M:8.1f}M  at-risk {r['at_risk_by_year'][y] / M:7.1f}M")
    print("lifetime", round(r["lifetime_at_risk"] / M, 1), "M,", round(r["lifetime_pct"] * 100, 1), "% · ALL CHECKS OK")
    if len(sys.argv) == 3 and sys.argv[1] == "--fixtures":
        fx = {"generated_by": "ira_reference.py", "params": {**P, "threshold_usd": {str(k): v for k, v in P["threshold_usd"].items()}},
              "money_tolerance_usd": 1, "absent_means": "null in expected = key must be absent or null",
              "cases": [{"name": n, "input": asdict(a), "expected": e} for n, a, e in cases()]}
        with open(sys.argv[2], "w", encoding="utf-8") as f:
            json.dump(fx, f, indent=1, ensure_ascii=False, default=str)
        print("fixtures written:", sys.argv[2], len(fx["cases"]), "cases")
