"""Acceptance test 4: an InvarsFit_*.py file (SMEFiTv2 flavour) runs on a new-SMEFiT fit.

  python check_invarsfit_v2.py INVARSFIT.py FIT_DIR [--card CARD.yaml]

Checks: the module imports with no third-party import other than numpy (the old
`from utils import inspect_model` must be gone); it defines MODEL_SPECS,
UV_COUPLINGS, INVARIANTS (=[inv1, inv2, ...] in order) and compute_invariants;
couplings are read as results["name"] (not results.name); every name in
UV_COUPLINGS is a free coefficient of CARD (if given) and of the fit; running it
as a script on FIT_DIR writes inv_posterior.json with one finite, real list per
invariant of the length of the posterior.
"""
import argparse, ast, json, math, os, re, subprocess, sys, importlib.util
import yaml
ap = argparse.ArgumentParser(); ap.add_argument("invars"); ap.add_argument("fit_dir"); ap.add_argument("--card")
a = ap.parse_args(); fails = []
src = open(a.invars).read(); tree = ast.parse(src)
imports = {n.names[0].name.split(".")[0] if isinstance(n, ast.Import) else (n.module or "").split(".")[0]
           for n in ast.walk(tree) if isinstance(n, (ast.Import, ast.ImportFrom))}
if imports - {"numpy", "json", "pathlib", "sys"}: fails.append(f"unexpected imports {imports - {'numpy', 'json', 'pathlib', 'sys'}}")
if re.search(r"(?<![\w])results\.[A-Za-z_]\w*", src): fails.append("attribute access results.<name> (use results[\"name\"])")
spec = importlib.util.spec_from_file_location("inv", a.invars); mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
for k in ("MODEL_SPECS", "UV_COUPLINGS", "INVARIANTS", "compute_invariants"):
    if not hasattr(mod, k): fails.append(f"missing {k}")
invs = sorted([k for k in vars(mod) if re.fullmatch(r"inv[0-9]+", k)], key=lambda s: int(s[3:]))
if [f.__name__ for f in getattr(mod, "INVARIANTS", [])] != invs: fails.append(f"INVARIANTS != {invs}")
fr = json.load(open(os.path.join(a.fit_dir, "fit_results.json")))
for c in getattr(mod, "UV_COUPLINGS", []):
    if c not in fr["free_parameters"]: fails.append(f"{c} is not a free parameter of the fit")
if a.card:
    cc = yaml.safe_load(open(a.card))["coefficients"]
    freec = [k for k, v in cc.items() if v.get("free", True)]
    if sorted(freec) != sorted(mod.UV_COUPLINGS): fails.append(f"UV_COUPLINGS {mod.UV_COUPLINGS} != card free params {freec}")
r = subprocess.run([sys.executable, a.invars, a.fit_dir], capture_output=True, text=True)
if r.returncode: fails.append("script failed: " + r.stderr.strip()[-400:])
else:
    out = json.load(open(os.path.join(a.fit_dir, "inv_posterior.json")))
    n = len(next(iter(fr["samples"].values())))
    for k in invs:
        v = out.get(k)
        if v is None or len(v) != n or not all(isinstance(x, float) and math.isfinite(x) for x in v):
            fails.append(f"{k}: missing, wrong length or non-finite samples")
print(f"{os.path.basename(a.invars)}: invariants={invs}")
for f in fails: print("  FAIL", f)
print("  RESULT:", "PASS" if not fails else "FAIL"); sys.exit(1 if fails else 0)
