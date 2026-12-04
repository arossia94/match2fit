"""New-SMEFiT counterpart of utilities/write_runcards.py.

Turns a match2fit Universal dictionary (out_UV_dict_*.yaml, or the mass-scan
out_UV_MasScan_dict_*.yaml) into a full new-SMEFiT runcard, the same card that
match2fit writes with "OutputFormat" -> "SMEFiTv2", taking the data block
(paths, covmat flags, datasets, external_chi2) from a base runcard.

Differences from write_runcards.py (old SMEFiT):
  * coefficients use {free, prior, baseline_value} / {free: false, value} /
    {free: false, vars, expr}; no constrain/min/max/is_mass;
  * no 'uv_couplings', 'order', 'result_path', 'nlive', 'maxiter' keys
    (orders are per dataset in the base runcard; the output directory is
    given with `smefit -o`);
  * --eft-order HO/NHO sets use_quad; there is no --qcd-order (orders are per
    dataset in the base runcard); the fit action is chosen with --action.

Usage:
  python write_runcards_v2.py DICT.yaml OUT.yaml [--base base_runcard_FCCee_v2.yaml]
         [--eft-order HO|NHO] [--action run_ultranest_fit|run_blackjax_fit|chi2_scan_table]

The base runcard defaults to base_runcard_FCCee_v2.yaml next to this script.
"""
import argparse
import os
import re
import sys

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import m2f_v2 as M  # noqa: E402


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dict", help="match2fit Universal dictionary (out_UV_dict_*.yaml or out_UV_MasScan_dict_*.yaml)")
    ap.add_argument("out", help="runcard to write")
    ap.add_argument("--base", default=os.path.join(HERE, "base_runcard_FCCee_v2.yaml"),
                    help="base runcard with the data block (default: %(default)s)")
    ap.add_argument("--eft-order", choices=["HO", "NHO"], default="HO",
                    help="HO: use_quad true (default); NHO: use_quad false")
    ap.add_argument("--action", default=None, help="replace the default action (run_ultranest_fit / mass_scan_table)")
    a = ap.parse_args(argv)

    with open(a.dict, encoding="utf-8") as f:
        d = yaml.safe_load(f)
    model = M.model_from_universal_dict(d)
    fname = os.path.basename(a.dict)
    loop = "1Loop" if "_1Loop" in fname else "Tree"
    with open(a.base, encoding="utf-8") as f:
        base = M.strip_base_comments(f.read())
    base = re.sub(r"(?m)^use_quad:.*$", f"use_quad: {'true' if a.eft_order == 'HO' else 'false'}", base)
    if model["kind"] == "uv":
        m = model["mass"]
        # m is a number, or a list for several masses (older dictionaries wrote
        # "m : {3., 4.5, 2.5}", which YAML reads as a mapping with those keys).
        masses = [float(x) for x in (m.keys() if isinstance(m, dict) else (m if isinstance(m, list) else [m]))]
        init = 1e3 * min(masses)
        mass_label = ", ".join(map(str, masses)) if isinstance(m, (dict, list)) else m
    else:
        init, mass_label = 1000.0, None
    txt = M.full_card_text(model, base, init, mass=mass_label, loop=loop, warn=lambda s: print(s, file=sys.stderr))
    if a.action:
        txt = re.sub(r"(?ms)^actions_:\n(  - .*\n)+", f"actions_:\n  - {a.action}\n", txt)
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(txt)
    print(f"{a.out}: kind={model['kind']} params={model['params']}")


if __name__ == "__main__":
    main()
