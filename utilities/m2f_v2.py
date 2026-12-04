"""Shared helpers for the match2fit -> new-SMEFiT ("SMEFiTv2") card format.

This module is the Python form of the rules that match2fit.wl applies with
"OutputFormat" -> "SMEFiTv2" (see dictPrinterUVcoup / dictPrinterUVmass and
$smefitV2Defaults there). utilities/write_runcards_v2.py and the acceptance
tests in tests/smefit_v2/ use it, so the rules live in one place on the Python
side. Keep it in sync with match2fit.wl.

Model representation used throughout
------------------------------------
    kind      : "uv" (UV-coupling scan) or "mass" (mass scan)
    params    : ordered list of the free parameters (UV couplings, or ["m"])
    wcs       : ordered dict  WC name (SMEFiT, "O...") -> list of terms
                term = (coefficient: float, powers: dict param -> nonzero int)
                A term with empty powers is a constant.
"""
from __future__ import annotations

import keyword
import math
import re
from collections import OrderedDict

# ----------------------------------------------------------------------------
# Constants of the spec
# ----------------------------------------------------------------------------
UV_PRIOR = (-100.0, 100.0)          # couplings without negative powers
NEG_POW_PRIOR = (0.001, 100.0)      # couplings with a negative power somewhere
UV_BASELINE = 0.0
NEG_POW_BASELINE = 1.0
MASS_PRIOR = (0.1, 300.0)           # TeV, as the old cards (min 0.1, max 300)
MASS_BASELINE = 1.0                 # TeV, inside MASS_PRIOR
MASS_NAME = "m"

# smefit.core._EXPR_NAMESPACE (new_smefit/smefit/core.py:22-32)
EXPR_NAMESPACE_NAMES = {"abs", "sqrt", "exp", "log", "sin", "cos", "tan", "pi"}
# Words PyYAML (YAML 1.1) turns into bool/null when unquoted.
YAML11_SPECIAL = {"yes", "no", "on", "off", "true", "false", "null", "y", "n", "~"}
IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")

# ----------------------------------------------------------------------------
# Number formatting
# ----------------------------------------------------------------------------
def yaml_float(x: float) -> str:
    """Float text that PyYAML (YAML 1.1), ruamel (YAML 1.2) and Python all read as
    the same float: mantissa always has a '.', exponent always has a sign.
    Equivalent of numToYAML in the negative-powers port of match2fit.wl."""
    x = float(x)
    if not math.isfinite(x):
        raise ValueError(f"non-finite number {x!r} cannot be written in a card")
    s = repr(x)                       # shortest round-trip repr
    if "e" in s:
        mant, exp = s.split("e")
        if "." not in mant:
            mant += ".0"
        if exp[0] not in "+-":
            exp = "+" + exp
        return f"{mant}e{exp}"
    if "." not in s:
        s += ".0"
    return s


def expr_number(x: float) -> str:
    """Number inside an expr string: anything Python parses; we use yaml_float."""
    return yaml_float(x)


# ----------------------------------------------------------------------------
# Names
# ----------------------------------------------------------------------------
def check_param_name(name: str, operator_names=()) -> list[str]:
    """Problems with a UV-coupling / mass name used in vars and expr."""
    errs = []
    if not isinstance(name, str) or not IDENT_RE.match(name):
        errs.append(f"'{name}' is not a plain ASCII identifier [A-Za-z_][A-Za-z0-9_]*")
        return errs
    if keyword.iskeyword(name) or keyword.issoftkeyword(name):
        errs.append(f"'{name}' is a Python keyword (expr is compiled as a lambda)")
    if name in EXPR_NAMESPACE_NAMES:
        errs.append(f"'{name}' shadows a function of the smefit expr namespace")
    if name.lower() in YAML11_SPECIAL:
        errs.append(f"'{name}' is read as bool/null by PyYAML")
    if name in operator_names:
        errs.append(f"'{name}' collides with a SMEFiT operator name")
    return errs


# ----------------------------------------------------------------------------
# Parsing the OLD formats
# ----------------------------------------------------------------------------
def _old_term(term: dict) -> tuple[float, dict]:
    """One addend of an old 'constrain' list: {var: [a, n]} or {var: a} (n=1)."""
    coef = 1.0
    powers = {}
    for var, pair in term.items():
        if isinstance(pair, (int, float)):
            a, n = float(pair), 1
        else:
            a, n = float(pair[0]), pair[1]
        if float(n) != int(n):
            raise ValueError(f"non-integer exponent {n!r} of {var}")
        n = int(n)
        coef *= a
        if n != 0:
            powers[var] = powers.get(var, 0) + n
    return coef, {k: v for k, v in powers.items() if v != 0}


def model_from_old_card(card: dict) -> dict:
    """Old-format match2fit SMEFiT card (UV scan or mass scan) -> model."""
    coeffs = card["coefficients"]
    free = [k for k, v in coeffs.items() if "constrain" not in v]
    kind = "mass" if any(coeffs[k].get("is_mass", False) for k in free) else "uv"
    wcs = OrderedDict()
    for name, d in coeffs.items():
        if "constrain" not in d:
            continue
        cons = d["constrain"] if isinstance(d["constrain"], list) else [d["constrain"]]
        wcs[name] = [_old_term(t) for t in cons]
    return {
        "kind": kind,
        "params": free,
        "wcs": wcs,
        "old_priors": {k: (coeffs[k].get("min"), coeffs[k].get("max")) for k in free},
        "rge": card.get("rge"),
        "meta": {k: card.get(k) for k in ("Model name", "UV Collection", "UV model")},
    }


def model_from_universal_dict(d: dict) -> dict:
    """out_UV_dict_*.yaml or out_UV_MasScan_dict_*.yaml -> model.

    In the dictionary every term lists every parameter; the first carries the
    numerical coefficient, the others [1, n]. WCs are named c..., SMEFiT O...
    """
    is_mass = "Fixed couplings" in d
    params = [MASS_NAME] if is_mass else list(d["UV couplings"])
    wcs = OrderedDict()
    for key, rel in d.items():
        if not (isinstance(key, str) and key.startswith("c") and isinstance(rel, list)):
            continue
        terms = []
        for t in rel:
            coef, powers = _old_term(t)
            if coef != 0.0:
                terms.append((coef, powers))
        wcs["O" + key[1:]] = terms
    mass = d.get("m")
    return {
        "kind": "mass" if is_mass else "uv",
        "params": params,
        "wcs": wcs,
        "mass": mass,
        "meta": {"Model name": d.get("Model name"), "UV Collection": d.get("UV Collection"),
                 "UV model": d.get("UV model")},
        "uv_coupling_value": d.get("UV couplings value"),
    }


# ----------------------------------------------------------------------------
# Building the NEW coefficients block
# ----------------------------------------------------------------------------
def negative_power_params(model: dict) -> list[str]:
    neg = {v for terms in model["wcs"].values() for _, p in terms for v, n in p.items() if n < 0}
    return [p for p in model["params"] if p in neg]


def term_to_expr(coef: float, powers: dict, params: list[str]) -> str:
    facs = [f"{v}**({powers[v]:d})" for v in params if powers.get(v, 0) != 0]
    return "*".join([expr_number(coef)] + facs)


def build_v2_coefficients(model: dict, warn=print) -> "OrderedDict[str, dict]":
    """Coefficients block of a SMEFiTv2 card, as plain Python objects."""
    params = model["params"]
    out = OrderedDict()
    for name, terms in model["wcs"].items():
        terms = [(c, p) for c, p in terms if c != 0.0]
        if not terms:
            continue                                   # zero WC: not written
        unknown = {v for _, p in terms for v in p} - set(params)
        if unknown:
            raise ValueError(f"{name}: expression uses undeclared parameters {unknown}")
        if all(not p for _, p in terms):               # constant WC
            out[name] = {"free": False, "value": float(sum(c for c, _ in terms))}
            continue
        # merge constants into one leading term, keep the order of the others
        const = sum(c for c, p in terms if not p)
        rest = [(c, p) for c, p in terms if p]
        pieces = ([expr_number(const)] if const != 0.0 else []) + [term_to_expr(c, p, params) for c, p in rest]
        out[name] = {"free": False, "vars": list(params), "expr": " + ".join(pieces)}
    neg = negative_power_params(model)
    if model["kind"] == "mass":
        lo, hi = MASS_PRIOR
        out[MASS_NAME] = {"free": True, "prior": {"dist": "uniform", "low": lo, "high": hi},
                          "baseline_value": MASS_BASELINE}
    else:
        if neg:
            warn(f"WARNING: UV coupling(s) {', '.join(neg)} appear with negative powers; prior "
                 f"restricted to [{NEG_POW_PRIOR[0]}, {NEG_POW_PRIOR[1]}], baseline_value {NEG_POW_BASELINE}.")
            if len(params) > 1:
                warn("WARNING: chi2_scan_table / plot_chi2_scan / run_individual_*_fits set the "
                     "non-scanned couplings to 0, which is singular for negative powers.")
        for p in params:
            lo, hi = NEG_POW_PRIOR if p in neg else UV_PRIOR
            out[p] = {"free": True, "prior": {"dist": "uniform", "low": lo, "high": hi},
                      "baseline_value": NEG_POW_BASELINE if p in neg else UV_BASELINE}
    return out


# ----------------------------------------------------------------------------
# YAML emission (hand-written, same layout match2fit should produce)
# ----------------------------------------------------------------------------
def coefficients_yaml(coeffs: "OrderedDict[str, dict]") -> str:
    lines = ["coefficients:"]
    for name, d in coeffs.items():
        lines.append(f"  {name}:")
        if d["free"]:
            pr = d["prior"]
            lines.append("    free: true")
            lines.append(f"    prior: {{dist: uniform, low: {yaml_float(pr['low'])}, high: {yaml_float(pr['high'])}}}")
            lines.append(f"    baseline_value: {yaml_float(d['baseline_value'])}")
        elif "value" in d:
            lines.append("    free: false")
            lines.append(f"    value: {yaml_float(d['value'])}")
        else:
            lines.append("    free: false")
            lines.append(f"    vars: [{', '.join(d['vars'])}]")
            lines.append(f"    expr: \"{d['expr']}\"")
    return "\n".join(lines) + "\n"


def rge_yaml(init_scale_gev: float, mass_scan: bool) -> str:
    note = "  # GeV; overridden per scan point by 1000*m" if mass_scan else "  # GeV = 1000 x lightest UV mass (TeV)"
    return ("rge:\n"
            f"  init_scale: {yaml_float(init_scale_gev)}{note}\n"
            "  obs_scale: dynamic\n"
            "  smeft_accuracy: integrate\n"
            "  yukawa: top\n"
            "  adm_QCD: false\n")


UV_RUN_BLOCK = """ultranest_settings:
  Run_settings:
    min_num_live_points: 1000
    dlogz: 0.5
    dKL: 0.5
    frac_remain: 0.001
    Lepsilon: 0.001
    max_num_improvement_loops: 0
actions_:
  - run_ultranest_fit
"""

MASS_RUN_BLOCK = """chi2_scan_settings:
  n_points: 50
actions_:
  - mass_scan_table
"""


def header_yaml(meta: dict, kind: str, mass, loop: str) -> str:
    model = meta.get("Model name") or "UserModel"
    coll = meta.get("UV Collection") or "UserCollection"
    what = "mass scan" if kind == "mass" else "UV-coupling scan"
    mass_txt = "" if mass is None else f", M = {mass} TeV"
    return (f"# match2fit card for new SMEFiT (OutputFormat -> \"SMEFiTv2\")\n"
            f"# Model name: {model}\n# UV Collection: {coll}\n# UV model: {model}\n"
            "meta:\n"
            f"  title: \"match2fit {what}: {model} ({coll}){mass_txt}, {loop}\"\n"
            f"  keywords: [\"match2fit\", \"{'mass_scan' if kind == 'mass' else 'uv_scan'}\", \"{coll}\", \"{model}\", \"{loop}\"]\n")


def full_card_text(model: dict, base_text: str, init_scale_gev: float, mass=None, loop="Tree", warn=print) -> str:
    coeffs = build_v2_coefficients(model, warn=warn)
    parts = [header_yaml(model["meta"], model["kind"], mass, loop),
             base_text.rstrip("\n") + "\n",
             coefficients_yaml(coeffs),
             rge_yaml(init_scale_gev, model["kind"] == "mass"),
             MASS_RUN_BLOCK if model["kind"] == "mass" else UV_RUN_BLOCK]
    return "\n".join(parts)


def strip_base_comments(text: str) -> str:
    """Base runcard text without its leading comment header."""
    out, started = [], False
    for line in text.splitlines():
        if not started and (line.startswith("#") or not line.strip()):
            continue
        started = True
        out.append(line)
    return "\n".join(out) + "\n"
