"""Acceptance test 1: a SMEFiTv2 card evaluates to the same WCs as the old-format card.

  python compare_eval_v2.py OLD.yaml NEW.yaml [--npoints 40] [--seed 1] [--rtol 1e-12]
                            [--old-smefit /path/to/smefit_release]

OLD.yaml: the card match2fit writes with "OutputFormat" -> "SMEFiT" (or a
          Universal dictionary out_UV_dict_* / out_UV_MasScan_dict_*).
NEW.yaml: the card written with "OutputFormat" -> "SMEFiTv2" for the same model.

Old side: evaluated with OLD smefit's CoefficientManager (numpy), loaded from
          <old smefit>/src/smefit/coefficients.py, where <old smefit> is
          --old-smefit or $OLD_SMEFIT (a smefit_release checkout; Universal
          dicts need neither: same formula, evaluated directly).
New side: NEW smefit's Coefficient / CoefficientGroup.resolve (JAX, float64),
          i.e. exactly what a fit evaluates. The card is read with
          reportengine's ruamel loader, as smefit does.

Checks
  * same set of free parameters; same set of non-zero WCs (zero WCs may be
    absent from the new card, never the other way round);
  * all WCs agree to rtol (default 1e-12, atol 1e-12 * max|WC|) at npoints random
    points inside the new priors (log-uniform in [0.05, 20] for couplings with
    negative powers, [0.3, 30] TeV for masses) plus the all-ones point;
  * single_free semantics: for every free coupling g, smefit's
    CoefficientGroup.single_free(g) evaluated at g equals the full evaluation
    with the other couplings at 0 (skipped where that point is singular, i.e.
    a non-target coupling has negative powers - reported as a warning);
  * Jacobian w.r.t. the free parameters is finite at the baseline point.
Exit code 0 if everything passes.
"""
import argparse, copy, importlib.util, io, math, os, sys, warnings
import numpy as np
import yaml
# m2f_v2 (the SMEFiTv2 rules on the Python side) lives in <repo>/utilities.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "utilities"))
import m2f_v2 as M
import jax, jax.numpy as jnp
jax.config.update("jax_enable_x64", True)
from reportengine.utils import yaml_rt
from smefit.core import Coefficient, CoefficientGroup

ap = argparse.ArgumentParser()
ap.add_argument("old"); ap.add_argument("new")
ap.add_argument("--old-smefit", default=os.environ.get("OLD_SMEFIT"),
                help="smefit_release checkout (old SMEFiT); default $OLD_SMEFIT")
ap.add_argument("--npoints", type=int, default=40); ap.add_argument("--seed", type=int, default=1)
ap.add_argument("--rtol", type=float, default=1e-12)
a = ap.parse_args()
fails, warns = [], []

old_raw = yaml.safe_load(open(a.old))
is_dict = "coefficients" not in old_raw
model = M.model_from_universal_dict(old_raw) if is_dict else M.model_from_old_card(old_raw)
new_card = yaml_rt.load(io.StringIO(open(a.new).read()))
newc = {k: dict(v) for k, v in new_card["coefficients"].items()}
grp = CoefficientGroup([Coefficient(name=k, **v) for k, v in newc.items()])
free_new = list(grp.free_names)

# ---------------------------------------------------------------- old evaluator
if not is_dict:
    if not a.old_smefit:
        sys.exit("compare_eval_v2.py: an old-format card needs --old-smefit or $OLD_SMEFIT (smefit_release checkout)")
    OLD_COEFFS = os.path.join(a.old_smefit, "src", "smefit", "coefficients.py")
    spec = importlib.util.spec_from_file_location("old_coeffs", OLD_COEFFS)
    old = importlib.util.module_from_spec(spec); spec.loader.exec_module(old)
    cm = old.CoefficientManager.from_dict(copy.deepcopy(old_raw["coefficients"]))
    old_free = list(cm.free_parameters.index)

def old_eval(point):
    if is_dict:
        return {n: sum(c * math.prod(point[v] ** k for v, k in p.items()) for c, p in terms)
                for n, terms in model["wcs"].items()}
    cm.set_free_parameters(np.array([point[n] for n in old_free], dtype=float))
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        cm.set_constraints()
    return {n: v for n, v in zip(cm.name, cm.value) if n not in old_free}

def new_eval(point, group=grp):
    r = group.resolve(jnp.array([point[n] for n in group.free_names], dtype=float))
    return {n: float(v) for n, v in zip(group.names, r) if n not in group.free_names}

# ---------------------------------------------------------------- structure
if sorted(model["params"]) != sorted(free_new):
    fails.append(f"free parameters differ: old {sorted(model['params'])} new {sorted(free_new)}")
neg = set(M.negative_power_params(model))
rng = np.random.default_rng(a.seed)

def draw():
    pt = {}
    for p in free_new:
        if model["kind"] == "mass":
            pt[p] = float(np.exp(rng.uniform(np.log(0.3), np.log(30.0))))
        elif p in neg:
            pt[p] = float(np.exp(rng.uniform(np.log(0.05), np.log(20.0))))
        else:
            pt[p] = float(rng.uniform(-6.0, 6.0))
    return pt

points = [{p: 1.0 for p in free_new}] + [draw() for _ in range(a.npoints)]
maxrel, n_cmp = 0.0, 0
for pt in points:
    o, n = old_eval(pt), new_eval(pt)
    scale = max([abs(v) for v in o.values()] + [1e-300])
    for name in set(o) | set(n):
        vo, vn = o.get(name, 0.0), n.get(name, 0.0)
        if name not in n and vo != 0.0:
            fails.append(f"{name}: non-zero in old card ({vo:.3e} at {pt}) but missing in new card"); continue
        if name not in o:
            fails.append(f"{name}: in new card but not in old card"); continue
        n_cmp += 1
        if not np.isclose(vn, vo, rtol=a.rtol, atol=1e-12 * scale):
            fails.append(f"{name}: old {vo!r} new {vn!r} at {pt}")
        elif vo != 0:
            maxrel = max(maxrel, abs(vn - vo) / abs(vo))

# ---------------------------------------------------------------- single_free
if model["kind"] == "uv" and len(free_new) > 1:
    pt = points[1]
    for g in free_new:
        others = [p for p in free_new if p != g]
        if neg & set(others):
            warns.append(f"single_free({g}): other coupling(s) {sorted(neg & set(others))} have negative powers -> "
                         "chi2_scan_table / individual fits are singular for this card")
            continue
        sub = grp.single_free(g)
        ref_pt = {p: (pt[p] if p == g else 0.0) for p in free_new}
        full = new_eval(ref_pt)
        part = new_eval({g: pt[g]}, sub)
        for name, v in full.items():
            if name in part:
                if not np.isclose(part[name], v, rtol=1e-12, atol=1e-300):
                    fails.append(f"single_free({g}): {name} = {part[name]} but full slice gives {v}")
            elif v != 0.0:
                fails.append(f"single_free({g}): {name} dropped although it is {v} on the slice (vars must list every coupling)")

# ---------------------------------------------------------------- gradient at baseline
base = jnp.array([newc[p].get("baseline_value", 0.0) for p in grp.free_names], dtype=float)
J = jax.jacfwd(grp.resolve)(base)
vals = grp.resolve(base)
if not (bool(jnp.all(jnp.isfinite(J))) and bool(jnp.all(jnp.isfinite(vals)))):
    fails.append("WCs or Jacobian not finite at the baseline point")

print(f"{os.path.basename(a.new)}: kind={model['kind']} params={free_new} points={len(points)} "
      f"comparisons={n_cmp} max rel diff={maxrel:.2e}")
for w in warns: print("  WARN", w)
for f in fails[:30]: print("  FAIL", f)
if len(fails) > 30: print(f"  ... {len(fails) - 30} more failures")
print("  RESULT:", "PASS" if not fails else "FAIL")
sys.exit(1 if fails else 0)
