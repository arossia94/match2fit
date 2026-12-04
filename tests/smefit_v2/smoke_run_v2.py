"""Acceptance test 3: a short real new-SMEFiT run on a SMEFiTv2 card, finite chi2 everywhere.

  python smoke_run_v2.py CARD.yaml OUTDIR [--n-points 5] [--quick] [--no-rge]
                         [--obs-scale 91.0] [--mass-range 1 20]
                         [--db /path/to/smefit_database] [--new-smefit /path/to/new_smefit]
  (--db and --new-smefit default to $SMEFIT_DATABASE and $NEW_SMEFIT)

Runs `smefit` (it must be on PATH, i.e. inside the new_smefit conda env) on a copy
of the card with:
  * absolute data/theory/external-chi2 paths (no .config/paths.yaml needed);
  * UV scans: actions_ = [chi2_scan_table], chi2_scan_settings.n_points = N
    (a 1D scan per free coupling; the other couplings are set to 0 by smefit's
    single_free, see the spec). With several couplings and negative powers this
    is singular by construction; the script then switches to
    `run_hessian_fit` with gradient descent from the baseline point instead.
  * mass scans: actions_ = [mass_scan_table], n_points = N, and the mass prior
    narrowed to --mass-range (TeV) so the RGE is solved only N times.
  * --quick: only LEP1_EWPOs_2006, LEP_eeWW_206GeV, ATLAS_STXS_runII_13TeV,
    FCCee_ww_365GeV-type sets are kept and external_chi2 is dropped (fast).
  * --obs-scale X replaces obs_scale: dynamic (fewer RGE solutions); --no-rge drops
    the rge block (not allowed for mass scans); --hessian forces run_hessian_fit
    for UV scans (fit_results.json with posterior samples, used by check_invarsfit_v2.py).
Then reads tables/*.csv (or fit_results.json) and fails unless every chi2 is finite.
"""
import argparse, glob, json, math, os, subprocess, sys, time
import yaml
import pandas as pd

ap = argparse.ArgumentParser()
ap.add_argument("card"); ap.add_argument("outdir")
ap.add_argument("--n-points", type=int, default=5)
ap.add_argument("--quick", action="store_true"); ap.add_argument("--no-rge", action="store_true")
ap.add_argument("--hessian", action="store_true", help="UV scans: run_hessian_fit (Laplace; singular at a minimum where couplings enter only squared)")
ap.add_argument("--ns", action="store_true", help="UV scans: short run_ultranest_fit (posterior samples, e.g. for InvarsFit)")
ap.add_argument("--obs-scale", type=float, default=None)
ap.add_argument("--mass-range", type=float, nargs=2, default=[1.0, 20.0])
ap.add_argument("--db", default=os.environ.get("SMEFIT_DATABASE"))
ap.add_argument("--new-smefit", default=os.environ.get("NEW_SMEFIT"))
a = ap.parse_args()
if not (a.db and a.new_smefit):
    sys.exit("smoke_run_v2.py: give --db and --new-smefit, or set $SMEFIT_DATABASE and $NEW_SMEFIT")

QUICK = ["LEP1_EWPOs_2006", "LEP_eeWW_206GeV", "ATLAS_STXS_runII_13TeV", "FCCee_ww_365GeV", "FCCee_zh_240GeV"]

def resolve(p):
    for k, v in {"smefit_database": a.db, "new_smefit": a.new_smefit}.items():
        if p == k or p.startswith(k + "/"):
            return v + p[len(k):]
    return p

c = yaml.safe_load(open(a.card))
# meta is kept on purpose: the run also checks that smefit accepts it
c["data_path"], c["theory_path"] = resolve(c["data_path"]), resolve(c["theory_path"])
if c.get("external_chi2"):
    c["external_chi2"] = {k: {**v, "path": resolve(v["path"])} for k, v in c["external_chi2"].items()}
mass_scan = "mass_scan_table" in c.get("actions_", [])
if a.quick:
    c["datasets"] = [d for d in c["datasets"] if d["name"] in QUICK] or c["datasets"][:3]
    c.pop("external_chi2", None)
if a.no_rge:
    if mass_scan: sys.exit("--no-rge is not possible for a mass scan")
    c.pop("rge", None)
elif a.obs_scale is not None and c.get("rge"):
    c["rge"]["obs_scale"] = a.obs_scale
for k in ("ultranest_settings", "blackjax_settings"):
    c.pop(k, None)
free = [k for k, v in c["coefficients"].items() if v.get("free", True)]
neg = {v for d in c["coefficients"].values() if "expr" in d
       for v in __import__("re").findall(r"([A-Za-z_]\w*)\*\*\(-", d["expr"])}
mode = ("mass_scan_table" if mass_scan else "run_ultranest_fit" if a.ns else
        "run_hessian_fit" if (a.hessian or (len(free) > 1 and neg)) else "chi2_scan_table")
if mass_scan:
    c["coefficients"][free[0]]["prior"].update(low=a.mass_range[0], high=a.mass_range[1])
    c["coefficients"][free[0]]["baseline_value"] = a.mass_range[0]
if mode == "run_ultranest_fit":
    c["ultranest_settings"] = {"Run_settings": {"min_num_live_points": 100, "dlogz": 0.5, "dKL": 0.5,
                                                "frac_remain": 0.01, "Lepsilon": 0.001, "max_num_improvement_loops": 0}}
elif mode == "run_hessian_fit":
    c["optimizer_settings"] = {"optimizer": "adam", "optimizer_hyperparams": {"learning_rate": 0.01}}
    c["gradient_descent_settings"] = {"sm_solution": False, "n_steps": 2000, "tol": 1e-8}
    c["hessian_settings"] = {"n_samples": 500}
else:
    c["chi2_scan_settings"] = {"n_points": a.n_points}
c["actions_"] = [mode]
os.makedirs(a.outdir, exist_ok=True)
run_card = os.path.join(a.outdir, "smoke_card.yaml")
yaml.safe_dump(c, open(run_card, "w"), sort_keys=False)
out = os.path.join(a.outdir, "out")
t0 = time.time()
logf = os.path.join(a.outdir, "smefit.log")
with open(logf, "w") as lf:   # streamed, so a long run can be followed with tail -f
    r = subprocess.run(["smefit", run_card, "-o", out], stdout=lf, stderr=subprocess.STDOUT, text=True)
r.stdout, r.stderr = open(logf).read(), ""
dt = time.time() - t0
print(f"{os.path.basename(a.card)}: action={mode} datasets={len(c['datasets'])} "
      f"ext_chi2={len(c.get('external_chi2') or {})} rge={'rge' in c} exit={r.returncode} time={dt:.0f}s")
fails = []
if r.returncode != 0:
    fails.append("smefit failed; tail of log:\n    " + "\n    ".join((r.stdout + r.stderr).strip().splitlines()[-12:]))
elif mode in ("run_hessian_fit", "run_ultranest_fit"):
    fr = json.load(open(os.path.join(out, "fit_results.json")))
    chi2 = fr.get("chi2"); bf = fr.get("best_fit_point", {})
    print(f"  chi2={chi2} best fit: { {k: bf.get(k) for k in free} }")
    if not (isinstance(chi2, (int, float)) and math.isfinite(chi2)): fails.append(f"chi2 not finite: {chi2}")
    bad = [k for k, v in bf.items() if v is None or not math.isfinite(v)]
    if bad: fails.append(f"non-finite best-fit values: {bad[:10]}")
else:
    csvs = sorted(glob.glob(os.path.join(out, "tables", "*.csv")))
    if not csvs: fails.append("no table written")
    for f in csvs:
        second = open(f).read().splitlines()[1].split("\t")
        if "chi2" in second:      # chi2_scan_table: two header rows (coefficient, value|chi2)
            df = pd.read_csv(f, sep="\t", header=[0, 1], index_col=0)
            chi = df.xs("chi2", axis=1, level=1)
        else:                     # mass_scan_table: one header row (mass, chi2)
            df = pd.read_csv(f, sep="\t", header=0, index_col=0)
            chi = df[["chi2"]]
        vals = chi.to_numpy(dtype=float).ravel()
        n_bad = int(sum(not math.isfinite(v) for v in vals))
        print(f"  {os.path.basename(f)}: {len(vals)} chi2 values, min={min(vals):.4g} max={max(vals):.4g}, non-finite={n_bad}")
        if n_bad: fails.append(f"{n_bad} non-finite chi2 values in {f}")
for f in fails: print("  FAIL", f)
print("  RESULT:", "PASS" if not fails else "FAIL")
sys.exit(1 if fails else 0)
