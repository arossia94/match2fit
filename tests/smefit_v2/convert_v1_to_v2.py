"""Reference converter: old-format match2fit SMEFiT card -> SMEFiTv2 card.

It applies the spec to the cards match2fit already writes with
"OutputFormat" -> "SMEFiT", so it produces the card that "OutputFormat" ->
"SMEFiTv2" must produce for the same model (up to number formatting and term
order, which compare_eval_v2.py does not care about).

Usage:
  python convert_v1_to_v2.py OLD.yaml NEW.yaml [--base base_runcard_FCCee_v2.yaml]
         [--loop Tree|1Loop] [--mass 10]
The loop label and mass default to what the file name says.
"""
import argparse, os, re, sys
import yaml
# m2f_v2 (the SMEFiTv2 rules on the Python side) lives in <repo>/utilities.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "utilities"))
import m2f_v2 as M

ap = argparse.ArgumentParser()
ap.add_argument("old"); ap.add_argument("new")
ap.add_argument("--base", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "utilities", "base_runcard_FCCee_v2.yaml"))
ap.add_argument("--loop", default=None); ap.add_argument("--mass", default=None)
a = ap.parse_args()

old = yaml.safe_load(open(a.old))
model = M.model_from_old_card(old)
fname = os.path.basename(a.old)
# the loop label ends the file name; "_1Loop" alone would also match the collection 1LoopMatching
loop = a.loop or ("1Loop" if fname.endswith("_1Loop.yaml") else "Tree")
mass = a.mass
if mass is None and model["kind"] == "uv":
    mm = re.search(r"_Mass_([0-9.]+)_", fname)
    mass = mm.group(1) if mm else None
uvcoup = None
if model["kind"] == "uv":
    init = float(old["rge"]["init_scale"]) if old.get("rge") else 1e3 * float(mass)
else:
    init = 1000.0
    # the old mass-scan card names the value of the UV couplings only in its file name
    mu = re.search(r"_UVcoup_(.+)_(?:Tree|1Loop)\.yaml$", fname)
    uvcoup = mu.group(1) if mu else None
base = M.strip_base_comments(open(a.base).read())
txt = M.full_card_text(model, base, init, mass=mass, loop=loop, warn=lambda s: print(s, file=sys.stderr), uvcoup=uvcoup)
open(a.new, "w").write(txt)
print(f"{a.new}: kind={model['kind']} params={model['params']} WCs={len(model['wcs'])}")
