"""Shared helpers for the match2fit -> new-SMEFiT ("SMEFiTv2") card format.

This module is the Python form of the rules that match2fit.wl applies with
"OutputFormat" -> "SMEFiTv2" (see dictPrinterUVcoup / dictPrinterUVmass,
writeSMEFiTv2Card, invarFilePrinterV2 and $smefitV2Defaults there).
utilities/convert_runcards.py, utilities/write_runcards_v2.py and the
acceptance tests in tests/smefit_v2/ use it, so the rules live in one place on
the Python side. Keep it in sync with match2fit.wl:
tests/runcard_converter/compare_with_match2fit.py checks that a card converted
from a Universal dictionary is the card match2fit writes itself.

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
import re
from collections import OrderedDict

from m2f_numbers import v2_num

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

MASS_SCAN_POINTS = 50               # chi2_scan_settings: n_points of mass_scan_table
UV_INIT_SCALE_NOTE = "GeV = 1000 x lightest UV mass (TeV)"
MASS_INIT_SCALE_NOTE = "GeV; placeholder, mass_scan_table sets it to 1000*m at each point"
CARD_COMMENT = 'match2fit card for new SMEFiT (OutputFormat -> "SMEFiTv2")'

# smefit.core._EXPR_NAMESPACE (new_smefit/smefit/core.py:22-32)
EXPR_NAMESPACE_NAMES = {"abs", "sqrt", "exp", "log", "sin", "cos", "tan", "pi"}
# Words PyYAML (YAML 1.1) turns into bool/null when unquoted.
YAML11_SPECIAL = {"yes", "no", "on", "off", "true", "false", "null", "y", "n", "~"}
IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
# The SMEFiT operator names: the 118 keys of SMEFIT_TO_WARSAW in smefit/wcxf.py,
# $smefitOperatorNames in match2fit.wl. A UV coupling can't be called like them.
SMEFIT_OPERATOR_NAMES = frozenset("""
O11qq O13qq O1dt O1qd O1qt O1qu O1ut O3pQ3 O3pl1 O3pl2 O3pl3 O3pq O81qq O83qq O8dt O8qd O8qt O8qu O8ut OQQ1 OQQ8
OQe OQl13 OQl1M OQl23 OQl2M OQl33 OQl3M OQmu OQt1 OQt8 OQta OWWW Obb Obp Ocp Oeb Oed Oee1111 Oee1122 Oee1133
Oee2222 Oee2233 Oee3333 Oeu Ol1b Ol1d Ol1u Ol2b Ol2d Ol2u Ol3b Ol3d Ol3u Ole1111 Ole1122 Ole1133 Ole2211 Ole2222
Ole2233 Ole3311 Ole3322 Ole3333 Oll1111 Oll1122 Oll1133 Oll1221 Oll1331 Oll2222 Oll2233 Oll2332 Oll3333 Omub Omud
Omup Omuu Op OpB OpBox OpD OpG OpQM OpW OpWB Opdi Ope Opl1 Opl2 Opl3 Opmu OpqMi Opt Opta Opui Oqe Oql13 Oql1M
Oql23 Oql2M Oql33 Oql3M Oqmu Oqta OtG OtW OtZ Otab Otad Otap Otau Ote Otl1 Otl2 Otl3 Otmu Otp Ott1 Otta
""".split())

# ----------------------------------------------------------------------------
# Number formatting
# ----------------------------------------------------------------------------
def yaml_float(x: float) -> str:
    """A number as match2fit writes it in a SMEFiTv2 card (v2Num): the
    shortest digits that give the float back, with a '.' in the mantissa and a
    sign in the exponent (1.0, 0.00002, 4.3e-7, 1.0e+6), so that PyYAML
    (YAML 1.1), ruamel (YAML 1.2) and Python all read the same float."""
    return v2_num(x)


def yaml_quoted(s) -> str:
    """Double-quoted YAML string (yamlQuoted of match2fit.wl)."""
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') + '"'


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
    if is_mass:
        # the parameter of the terms is the heavy mass, which match2fit calls m
        used = [v for terms in wcs.values() for _, p in terms for v in p]
        params = list(dict.fromkeys(used)) or [MASS_NAME]
    else:
        params = list(d["UV couplings"])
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
    note = MASS_INIT_SCALE_NOTE if mass_scan else UV_INIT_SCALE_NOTE
    return ("rge:\n"
            f"  init_scale: {yaml_float(init_scale_gev)}  # {note}\n"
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

MASS_RUN_BLOCK = f"""chi2_scan_settings:
  n_points: {MASS_SCAN_POINTS}
actions_:
  - mass_scan_table
"""


def header_yaml(meta: dict, kind: str, mass, loop: str, comments=(), uvcoup=None) -> str:
    """Header comments and meta block of writeSMEFiTv2Card. mass is the label of
    the UV mass(es) in the title of a UV-coupling scan; uvcoup the value of the
    UV couplings in the title of a mass scan; comments are extra header lines
    (match2fit writes the matching results file and the export date)."""
    model = meta.get("Model name") or "UserModel"
    coll = meta.get("UV Collection") or "UserCollection"
    if kind == "mass":
        title = f"match2fit mass scan: {model} ({coll})" + ("" if uvcoup is None else f", UV couplings = {uvcoup}") + f", {loop}"
    else:
        title = f"match2fit UV-coupling scan: {model} ({coll})" + ("" if mass is None else f", M = {mass} TeV") + f", {loop}"
    keywords = ["match2fit", "mass_scan" if kind == "mass" else "uv_scan", coll, model, loop]
    lines = [CARD_COMMENT, f"Model name: {model}", f"UV Collection: {coll}", f"UV model: {model}", *comments]
    return ("".join(f"# {c}\n" for c in lines)
            + "meta:\n"
            + f"  title: {yaml_quoted(title)}\n"
            + f"  keywords: [{', '.join(yaml_quoted(k) for k in keywords)}]\n")


def full_card_text(model: dict, base_text: str, init_scale_gev: float, mass=None, loop="Tree", warn=print,
                   comments=(), uvcoup=None) -> str:
    """The SMEFiTv2 card of a model, as writeSMEFiTv2Card writes it."""
    coeffs = build_v2_coefficients(model, warn=warn)
    parts = [header_yaml(model["meta"], model["kind"], mass, loop, comments=comments, uvcoup=uvcoup),
             base_text.rstrip("\n") + "\n",
             coefficients_yaml(coeffs),
             rge_yaml(init_scale_gev, model["kind"] == "mass"),
             MASS_RUN_BLOCK if model["kind"] == "mass" else UV_RUN_BLOCK]
    return "\n".join(parts)


# ----------------------------------------------------------------------------
# From a Universal dictionary (m2f_universal.UniversalCard)
# ----------------------------------------------------------------------------
def name_problems(card) -> list[str]:
    """Problems with the parameter names of a UniversalCard in a SMEFiTv2 card
    (smefitV2NameProblems of match2fit.wl): they become Python and YAML names."""
    if card.kind == "mass":
        return []                     # the mass is always written as m
    ops = SMEFIT_OPERATOR_NAMES | set(card.wc_names)
    return [f"UV coupling {e}" for p in card.params for e in check_param_name(p, ops)]


def card_text_from_universal(card, base_text: str, warn=print, extra_comments=()) -> str:
    """The SMEFiTv2 card that match2fit writes for the model of a Universal
    dictionary (a m2f_universal.UniversalCard), the "Export date" comment and
    the spelling of the last digits of some coefficients aside: the Universal
    dictionary rounds the WCs to machine numbers before decomposing them, the
    SMEFiTv2 writer after. Raises ValueError for a card match2fit would refuse."""
    problems = name_problems(card)
    if problems:
        raise ValueError("; ".join(problems) + ". match2fit does not write this SMEFiTv2 card; "
                         "rename the coupling(s) with the option \"UVFlavourAssumption\"")
    model = card.to_model()
    if card.kind == "mass":
        if len(card.params) != 1:
            raise ValueError(f"a SMEFiTv2 mass-scan card needs exactly one UV mass, since mass_scan_table "
                             f"scans a single free coefficient; the dictionary has {card.params}")
        # match2fit always calls the mass m in the SMEFiTv2 cards
        old = card.params[0]
        model["params"] = [MASS_NAME]
        model["wcs"] = OrderedDict((k, [(c, {MASS_NAME if v == old else v: n for v, n in p.items()}) for c, p in t])
                                   for k, t in model["wcs"].items())
        init, mass_label = 1000.0, None
    else:
        init = 1000.0 * min(card.mass_values)
        mass_label = ", ".join(card.mass_py(yaml_float)) if card.mass_is_list else card.mass_string
    comments = [f"Matching results address: {card.address}", f"Export date: {card.export_date}", *extra_comments]
    return full_card_text(model, base_text, init, mass=mass_label, loop=card.loop, warn=warn,
                          comments=comments, uvcoup=card.uvcoup if card.kind == "mass" else None)


def card_file_name(card) -> str:
    """Name match2fit gives the SMEFiTv2 card of the model of a UniversalCard."""
    if card.kind == "mass":
        return f"SMEFiTv2_runcard_MassScan_{card.collection}_Mod_{card.model}_UVcoup_{card.uvcoup}_{card.loop}.yaml"
    return f"SMEFiTv2_runcard_{card.collection}_Mod_{card.model}_Mass_{card.mass_string}_{card.loop}.yaml"


# ----------------------------------------------------------------------------
# InvarsFit files
# ----------------------------------------------------------------------------
_INV_DEF_RE = re.compile(r"^def (inv\d+)\(results\):\s*$")
_INV_VAR_RE = re.compile(r"^\t(?P<name>[A-Za-z_][A-Za-z0-9_]*) = results\.(?P=name)\s*$")
_INV_RET_RE = re.compile(r"^\treturn (?P<expr>.+?)\s*$")

INVARS_TAIL = '''
INVARIANTS = [{invariants}]


def load_samples(fit_dir):
    """Posterior samples of a new-SMEFiT joint fit, as {{name: np.ndarray}}."""
    with open(pathlib.Path(fit_dir) / "fit_results.json", encoding="utf-8") as f:
        samples = json.load(f)["samples"]
    if samples is None:
        raise ValueError(f"{{fit_dir}}: no posterior samples (best-fit-only run?)")
    missing = [c for c in UV_COUPLINGS if c not in samples]
    if missing:
        raise KeyError(f"{{fit_dir}}: UV couplings {{missing}} not in the fit (individual fit or other model?)")
    return {{k: np.asarray(v, dtype=float) for k, v in samples.items()}}


def compute_invariants(fit_dir):
    results = load_samples(fit_dir)
    out = {{}}
    for inv in INVARIANTS:
        val = np.real_if_close(np.asarray(inv(results)))
        if np.iscomplexobj(val):
            raise ValueError(f"{{inv.__name__}} is complex on the posterior samples")
        out[inv.__name__] = val
    return out


if __name__ == "__main__":
    fit_dir = pathlib.Path(sys.argv[1])
    invariants = compute_invariants(fit_dir)
    with open(fit_dir / "inv_posterior.json", "w", encoding="utf-8") as f:
        json.dump({{k: v.tolist() for k, v in invariants.items()}}, f)
    print(f"wrote {{fit_dir / 'inv_posterior.json'}}: {{list(invariants)}}")
'''


def invars_file_name(card) -> str:
    """Name of the InvarsFit file of a UV-coupling scan, the same in every format."""
    return f"InvarsFit_{card.collection}_Model_{card.model}_Mass_{card.mass_string}_{card.loop}.py"


def invarsfit_v2_text(old_text: str, card) -> str:
    """The SMEFiTv2 InvarsFit file (invarFilePrinterV2) from the InvarsFit file
    match2fit writes with the Universal and SMEFiT formats (invarFilePrinter)
    for the same model. The inv1, inv2, ... bodies are the same; only the way
    they read the couplings and the code around them change."""
    defs, cur = [], None
    for line in old_text.splitlines():
        m = _INV_DEF_RE.match(line)
        if m:
            cur = [m.group(1), [], None]
            defs.append(cur)
            continue
        if cur is None or not line.strip():
            continue
        m = _INV_VAR_RE.match(line)
        if m and cur[2] is None:
            cur[1].append(m.group("name"))
            continue
        m = _INV_RET_RE.match(line)
        if m and cur[2] is None:
            cur[2] = m.group("expr")
            continue
        raise ValueError(f"unexpected line in {cur[0]} of the InvarsFit file: {line!r}")
    if "MODEL_SPECS" not in old_text:
        raise ValueError("not an InvarsFit file written by match2fit (no MODEL_SPECS)")
    for name, _, expr in defs:
        if expr is None:
            raise ValueError(f"{name} of the InvarsFit file has no return line")
    mass_py = card.mass_py(yaml_float)
    mass_value = f"[{', '.join(mass_py)}]" if card.mass_is_list else mass_py[0]
    mass_label = ", ".join(mass_py)
    fname = invars_file_name(card)
    out = [f'"""UV invariants of the model {card.model} (collection {card.collection}), M = {mass_label} TeV, {card.loop} card.',
           "The invariants are built from the tree-level matching.",
           "",
           'Written by match2fit (OutputFormat -> "SMEFiTv2") for fits run with new SMEFiT.',
           "Usage:",
           f"    python {fname} <fit_output_dir>",
           "reads <fit_output_dir>/fit_results.json (posterior samples of the UV couplings)",
           "and writes <fit_output_dir>/inv_posterior.json with one list of samples per invariant.",
           '"""',
           "import json", "import pathlib", "import sys", "", "import numpy as np", "",
           f'MODEL_SPECS = dict(id="{card.model}", collection="{card.collection}", mass={mass_value}, loop="{card.loop}")',
           "UV_COUPLINGS = [" + ", ".join(f'"{c}"' for c in card.params) + "]",
           "", ""]
    for name, variables, expr in defs:
        out.append(f"def {name}(results):")
        out += [f'\t{v} = results["{v}"]' for v in variables]
        out += [f"\treturn {expr}", ""]
    return "\n".join(out) + "\n" + INVARS_TAIL.format(invariants=", ".join(name for name, _, _ in defs))


def strip_base_comments(text: str) -> str:
    """Base runcard text without its leading comment header."""
    out, started = [], False
    for line in text.splitlines():
        if not started and (line.startswith("#") or not line.strip()):
            continue
        started = True
        out.append(line)
    return "\n".join(out) + "\n"
