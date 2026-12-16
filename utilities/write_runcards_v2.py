"""New-SMEFiT counterpart of utilities/write_runcards.py.

Turns one match2fit Universal dictionary (out_UV_dict_*.yaml, or the mass-scan
out_UV_MasScan_dict_*.yaml) into the new-SMEFiT runcard that match2fit writes
with "OutputFormat" -> "SMEFiTv2", taking the data block (paths, covmat flags,
datasets, external_chi2) from a base runcard.

This is the one-file form of utilities/convert_runcards.py -f SMEFiTv2, which
also converts whole directories, writes the old-SMEFiT cards and the InvarsFit
files, and names the cards as match2fit does.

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
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import m2f_v1 as V1  # noqa: E402
import m2f_v2 as M  # noqa: E402
from convert_runcards import _replace_actions  # noqa: E402
from m2f_universal import UniversalFormatError, read_universal  # noqa: E402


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

    try:
        card = read_universal(a.dict)
    except UniversalFormatError as e:
        sys.exit(f"ERROR: {e}")
    with open(a.base, encoding="utf-8") as f:
        base = V1.set_use_quad(M.strip_base_comments(f.read()), a.eft_order == "HO")
    try:
        txt = M.card_text_from_universal(card, base, warn=lambda s: print(s, file=sys.stderr),
                                         extra_comments=[f"Converted from {os.path.basename(a.dict)} by utilities/write_runcards_v2.py"])
    except ValueError as e:
        sys.exit(f"ERROR: {a.dict}: {e}")
    if a.action:
        txt = _replace_actions(txt, a.action)
    with open(a.out, "w", encoding="utf-8", newline="\n") as f:
        f.write(txt)
    print(f"{a.out}: kind={card.kind} params={card.params}")


if __name__ == "__main__":
    main()
