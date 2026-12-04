"""Acceptance test 2: static validation of a match2fit SMEFiTv2 card.

  python validate_v2_card.py CARD.yaml [--db /path/to/smefit_database]
                             [--new-smefit /path/to/new_smefit] [--no-files]
  --db and --new-smefit default to $SMEFIT_DATABASE and $NEW_SMEFIT; they are
  needed unless --no-files.

Checks (each failure is printed; exit code 1 if any):
  text      no Mathematica artefacts ('*^', '`', 'Complex', 'I*'), no unsigned
            exponents ('1.e20'), no tabs;
  yaml      parses with PyYAML and with reportengine's ruamel loader to the same
            data; every numeric field (value, low, high, baseline_value,
            init_scale) is a number under BOTH loaders; names load as str;
  keys      only new-SMEFiT keys: no constrain/min/max/is_mass/uv_couplings/
            order/result_path/nlive/maxiter/... ; coefficient sub-keys within
            {free, prior, value, expr, vars, baseline_value};
  coeffs    smefit.core.Coefficient accepts every entry; CoefficientGroup builds;
            every WC name is a SMEFiT operator (smefit.wcxf.SMEFIT_TO_WARSAW);
            parameter names are safe identifiers (m2f_v2.check_param_name);
            expr matches the term grammar  NUM ( '*' NAME '**(' INT ')' )*  joined
            by ' + ', uses only names listed in vars, and vars == all free params;
  priors    uniform; UV couplings [-100,100] baseline 0, or [0.001,100] baseline
            1 when the coupling has a negative power somewhere; baseline inside
            the prior; mass scans: exactly one free parameter 'm', 0 < low < high;
  rge       present, init_scale > 0, keys within smefit's parse_rge known keys;
  actions   UV scan: a fit action + its settings block; mass scan:
            mass_scan_table + chi2_scan_settings + rge;
  eval      all WCs finite at the baseline point;
  files     (unless --no-files) every dataset has <data_path>/<name>.yaml and
            <theory_path>/<name>.json with its order (and theory_cov_<x>) as key;
            every external_chi2 path exists and defines the class named by its key;
  smefit    the new-SMEFiT skill validator validate_runcard.py --strict passes
            (run on a copy with absolute paths).
"""
import argparse, ast, io, json, keyword, os, re, subprocess, sys, tempfile
import yaml
# m2f_v2 (the SMEFiTv2 rules on the Python side) lives in <repo>/utilities.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "utilities"))
import m2f_v2 as M

ap = argparse.ArgumentParser()
ap.add_argument("card")
ap.add_argument("--db", default=os.environ.get("SMEFIT_DATABASE"))
ap.add_argument("--new-smefit", default=os.environ.get("NEW_SMEFIT"))
ap.add_argument("--no-files", action="store_true")
a = ap.parse_args()
if not a.no_files and not (a.db and a.new_smefit):
    sys.exit("validate_v2_card.py: give --db and --new-smefit (or $SMEFIT_DATABASE and $NEW_SMEFIT), or --no-files")
if a.new_smefit:
    sys.path.insert(0, a.new_smefit)
fails, warns = [], []
F, W = fails.append, warns.append
text = open(a.card).read()

# ------------------------------------------------------------------ text
for pat, why in [(r"\*\^", "Mathematica exponent '*^'"), (r"`", "precision mark '`'"),
                 (r"Complex|\bI\*|\*I\b", "complex number"), (r"\t", "tab character")]:
    if re.search(pat, text):
        F(f"text: {why} found")
nocomment = "\n".join(re.sub(r"(^|\s)#.*$", "", l) for l in text.splitlines())
for mm in re.finditer(r"(?<![\w.])[0-9]+\.?[0-9]*[eE][0-9]+", nocomment):
    F(f"text: unsigned exponent '{mm.group(0)}' (PyYAML reads it as a string)")

# ------------------------------------------------------------------ yaml
from reportengine.utils import yaml_rt
card_py = yaml.safe_load(text)
card = yaml_rt.load(io.StringIO(text))
def plain(x):
    if isinstance(x, dict): return {str(k): plain(v) for k, v in x.items()}
    if isinstance(x, list): return [plain(v) for v in x]
    if isinstance(x, bool) or x is None or isinstance(x, str): return x
    if isinstance(x, (int, float)): return float(x)
    return str(x)
if plain(card_py) != plain(card):
    F("yaml: PyYAML and ruamel give different data")

def is_num(x): return isinstance(x, (int, float)) and not isinstance(x, bool)

OLD_TOP = {"uv_couplings", "order", "default_order", "result_path", "result_ID", "nlive", "maxiter",
           "frac_remain", "lepsilon", "target_evidence_unc", "target_post_unc", "n_samples",
           "single_parameter_fits", "pairwise_fits", "Model name", "UV Collection", "UV model"}
for k in card:
    if k in OLD_TOP:
        F(f"keys: old-SMEFiT top-level key '{k}'")
coeffs = card.get("coefficients") or {}
if not coeffs:
    F("keys: no coefficients")
ALLOWED_C = {"free", "prior", "value", "expr", "vars", "baseline_value"}

# ------------------------------------------------------------------ coefficients
from smefit.core import Coefficient, CoefficientGroup
from smefit.wcxf import SMEFIT_TO_WARSAW
OPS = set(SMEFIT_TO_WARSAW)
free = [k for k, v in coeffs.items() if v.get("free", True)]
mass_scan = "mass_scan_table" in (card.get("actions_") or [])
objs = []
for name, d in coeffs.items():
    for k in d:
        if k not in ALLOWED_C:
            F(f"coeffs.{name}: key '{k}' is not a new-SMEFiT coefficient key")
    if not isinstance(name, str):
        F(f"coeffs: name {name!r} is not a string"); continue
    for k in ("value", "baseline_value"):
        if k in d and not (is_num(d[k]) and is_num(card_py["coefficients"][name][k])):
            F(f"coeffs.{name}.{k}: {d[k]!r} is not a number under both YAML loaders")
    try:
        objs.append(Coefficient(name=name, **{k: v for k, v in d.items() if k in ALLOWED_C}))
    except Exception as e:
        F(f"coeffs.{name}: smefit.core.Coefficient rejects it: {e}")
    if d.get("free", True):
        for e in M.check_param_name(name, OPS):
            F(f"coeffs.{name}: {e}")
        continue
    if name not in OPS:
        F(f"coeffs.{name}: not a SMEFiT operator name")
    if "expr" in d:
        ex = d["expr"]
        if not isinstance(ex, str):
            F(f"coeffs.{name}.expr is not a string"); continue
        if list(d.get("vars") or []) and sorted(d["vars"]) != sorted(free):
            F(f"coeffs.{name}.vars {list(d['vars'])} != all free parameters {free}")
        num = r"-?[0-9]+(\.[0-9]*)?([eE][-+][0-9]+)?"
        term = rf"{num}(\*[A-Za-z_][A-Za-z0-9_]*\*\*\(-?[0-9]+\))*"
        if not re.fullmatch(rf"{term}( \+ {term})*", ex):
            F(f"coeffs.{name}.expr does not follow the term grammar: {ex[:120]}")
        try:
            names = {n.id for n in ast.walk(ast.parse(ex, mode="eval")) if isinstance(n, ast.Name)}
        except SyntaxError as e:
            F(f"coeffs.{name}.expr is not valid Python: {e}"); continue
        if not names <= set(d.get("vars") or []):
            F(f"coeffs.{name}.expr uses {names - set(d.get('vars') or [])} not in vars")
try:
    grp = CoefficientGroup(objs)
except Exception as e:
    F(f"coeffs: CoefficientGroup fails: {e}"); grp = None

# ------------------------------------------------------------------ priors / baseline
neg = set()
for name, d in coeffs.items():
    if "expr" in d:
        neg |= {v for v, n in re.findall(r"([A-Za-z_][A-Za-z0-9_]*)\*\*\((-?[0-9]+)\)", d["expr"]) if int(n) < 0}
for p in free:
    d = coeffs[p]; pr = d.get("prior") or {}
    if pr.get("dist") != "uniform":
        F(f"prior.{p}: dist must be uniform (scan ranges are read from it)"); continue
    lo, hi = pr.get("low"), pr.get("high")
    if not (is_num(lo) and is_num(hi) and is_num(card_py["coefficients"][p]["prior"]["low"])
            and is_num(card_py["coefficients"][p]["prior"]["high"]) and lo < hi):
        F(f"prior.{p}: low/high must be numbers with low < high, got {lo!r}, {hi!r}"); continue
    b = d.get("baseline_value", 0.0)
    if not (lo <= b <= hi):
        F(f"prior.{p}: baseline_value {b} outside [{lo}, {hi}]")
    if mass_scan:
        if lo <= 0: F(f"prior.{p}: mass range must be > 0 TeV, got low={lo}")
    elif p in neg:
        if (lo, hi) != M.NEG_POW_PRIOR: F(f"prior.{p}: negative powers -> prior must be {M.NEG_POW_PRIOR}, got {(lo, hi)}")
        if b == 0: F(f"prior.{p}: negative powers -> baseline_value must be non-zero")
        if b != M.NEG_POW_BASELINE: W(f"prior.{p}: baseline_value {b} (spec: {M.NEG_POW_BASELINE})")
    else:
        if (lo, hi) != M.UV_PRIOR: F(f"prior.{p}: prior must be {M.UV_PRIOR}, got {(lo, hi)}")
        if b != M.UV_BASELINE: W(f"prior.{p}: baseline_value {b} (spec: {M.UV_BASELINE})")
if mass_scan and free != [M.MASS_NAME]:
    F(f"mass scan: free parameters must be exactly ['{M.MASS_NAME}'], got {free}")

# ------------------------------------------------------------------ rge / actions
rge = card.get("rge")
RGE_KEYS = {"init_scale", "obs_scale", "smeft_accuracy", "yukawa", "adm_QCD", "rg_matrix", "scale_variation"}
if rge is None:
    (F if mass_scan else W)("rge: block missing" + (" (mass_scan_table requires it)" if mass_scan else ""))
else:
    for k in rge:
        if k not in RGE_KEYS: F(f"rge: unknown key '{k}'")
    if not (is_num(rge.get("init_scale")) and is_num(card_py["rge"].get("init_scale")) and rge["init_scale"] > 0):
        F(f"rge.init_scale must be a positive number, got {rge.get('init_scale')!r}")
    if not isinstance(rge.get("adm_QCD", False), bool):
        F("rge.adm_QCD must be a bool")
acts = card.get("actions_") or []
if not acts: F("actions_: missing")
if mass_scan and "chi2_scan_settings" not in card: F("mass scan without chi2_scan_settings")
for act, blk in [("run_ultranest_fit", "ultranest_settings"), ("run_blackjax_fit", "blackjax_settings")]:
    if act in acts and blk not in card: F(f"{act} without {blk}")

# ------------------------------------------------------------------ eval at baseline
if grp is not None:
    import jax, jax.numpy as jnp
    jax.config.update("jax_enable_x64", True)
    base = jnp.array([coeffs[p].get("baseline_value", 0.0) for p in grp.free_names], dtype=float)
    vals = grp.resolve(base)
    bad = [n for n, v in zip(grp.names, vals) if not bool(jnp.isfinite(v))]
    if bad: F(f"eval: non-finite WCs at the baseline point: {bad[:10]}")

# ------------------------------------------------------------------ files
def resolve(path):
    prefixes = {"smefit_database": a.db, "new_smefit": a.new_smefit}
    for k, v in prefixes.items():
        if path == k or path.startswith(k + "/"):
            return v + path[len(k):]
    return path
if not a.no_files:
    dp, tp = resolve(str(card.get("data_path", ""))), resolve(str(card.get("theory_path", "")))
    for e in card.get("datasets") or []:
        n, o = e["name"], e["order"]
        if not os.path.exists(f"{dp}/{n}.yaml"): F(f"files: {dp}/{n}.yaml missing")
        tj = f"{tp}/{n}.json"
        if not os.path.exists(tj): F(f"files: {tj} missing"); continue
        th = json.load(open(tj))
        if o not in th: F(f"files: order {o} not in {n}.json (has {[k for k in th if k.isupper() or '_' in k][:6]})")
        tc = e.get("theory_cov")
        if tc and f"theory_cov_{tc}" not in th: F(f"files: theory_cov_{tc} not in {n}.json")
    for cls, d in (card.get("external_chi2") or {}).items():
        p = resolve(str(d.get("path", "")))
        if not os.path.exists(p): F(f"files: external_chi2 {cls}: {p} missing"); continue
        if not re.search(rf"(?m)^class {cls}\b", open(p).read()):
            F(f"files: external_chi2 {cls}: no class {cls} in {p}")
    # the skill validator, on a copy with absolute paths
    tmp = dict(card_py)
    tmp["data_path"], tmp["theory_path"] = dp, tp
    if tmp.get("external_chi2"):
        tmp["external_chi2"] = {k: {**v, "path": resolve(v["path"])} for k, v in tmp["external_chi2"].items()}
    with tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False) as fh:
        yaml.safe_dump(tmp, fh, sort_keys=False); tmpname = fh.name
    val = os.path.join(a.new_smefit, ".agents/skills/smefit-runcard/scripts/validate_runcard.py")
    r = subprocess.run([sys.executable, val, tmpname, "--strict"], capture_output=True, text=True)
    if r.returncode != 0:
        F("smefit validate_runcard.py --strict failed:\n    " + "\n    ".join(r.stdout.strip().splitlines()[-15:]))
    os.unlink(tmpname)

print(f"{os.path.basename(a.card)}: {'mass scan' if mass_scan else 'UV scan'}, free={free}, "
      f"WCs={len(coeffs) - len(free)}, negative-power params={sorted(neg)}")
for w in warns: print("  WARN", w)
for f in fails: print("  FAIL", f)
print("  RESULT:", "PASS" if not fails else "FAIL")
sys.exit(1 if fails else 0)
