"""Check utilities/convert_runcards.py against match2fit itself.

generate_reference.wls prints each test case with match2fit in the three
output formats. This script converts the Universal dictionary of each case
with convert_runcards.py and compares the result with the SMEFiT and SMEFiTv2
cards (and InvarsFit files) that match2fit wrote:

  * same files and same number of lines;
  * every line identical, or differing only in numbers that agree to a
    relative 1e-12 (the Universal dictionary rounds the WCs to machine numbers
    before decomposing them, the SMEFiT and SMEFiTv2 writers after, so the last
    digit of a coefficient can differ);
  * ignored: the "Export date" comment of the SMEFiTv2 cards and the
    "Converted from" comment the converter adds;
  * the InvarsFit file of the SMEFiT format is the one of the Universal format.

Usage (from the repository root):
    wolframscript -file tests/runcard_converter/generate_reference.wls /tmp/m2f_ref
    python3 tests/runcard_converter/compare_with_match2fit.py /tmp/m2f_ref
The SMEFiT cards are converted with the dataset list match2fit used
(OUTDIR/data_summary_used.yaml), so no network access is needed.
"""
import argparse
import filecmp
import glob
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CONVERTER = os.path.join(HERE, "..", "..", "utilities", "convert_runcards.py")
NUM = re.compile(r"(?<![\w.])[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?(?![\w.])")
IGNORED = re.compile(r"^# (Export date|Converted from)\b")
RTOL = 1e-12


def compare_lines(a: str, b: str):
    """None if the lines agree, else a reason."""
    if a == b:
        return None
    if NUM.sub("#", a) != NUM.sub("#", b):
        return "text differs"
    for x, y in zip(NUM.findall(a), NUM.findall(b)):
        fx, fy = float(x), float(y)
        if abs(fx - fy) > RTOL * max(abs(fx), abs(fy)):
            return f"number {x} vs {y}"
    return "digits"


def compare_files(conv: str, ref: str, report: list) -> bool:
    with open(conv, encoding="utf-8") as f:
        a = [ln for ln in f.read().splitlines() if not IGNORED.match(ln)]
    with open(ref, encoding="utf-8") as f:
        b = [ln for ln in f.read().splitlines() if not IGNORED.match(ln)]
    name = os.path.basename(ref)
    if len(a) != len(b):
        report.append(f"FAIL  {name}: {len(a)} lines converted, {len(b)} written by match2fit")
        for i, (x, y) in enumerate(zip(a, b)):
            if compare_lines(x, y) not in (None, "digits"):
                report.append(f"        first difference at line {i + 1}:\n          converted: {x}\n          match2fit: {y}")
                break
        return False
    same, digits, bad = 0, 0, []
    for i, (x, y) in enumerate(zip(a, b)):
        why = compare_lines(x, y)
        if why is None:
            same += 1
        elif why == "digits":
            digits += 1
        else:
            bad.append((i + 1, why, x, y))
    if bad:
        report.append(f"FAIL  {name}: {len(bad)} line(s) differ")
        for i, why, x, y in bad[:5]:
            report.append(f"        line {i} ({why}):\n          converted: {x}\n          match2fit: {y}")
        return False
    report.append(f"ok    {name}: {same} lines identical" + (f", {digits} with last-digit differences" if digits else ""))
    return True


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("refdir", help="output directory of generate_reference.wls")
    ap.add_argument("--python", default=sys.executable, help="interpreter that runs the converter")
    a = ap.parse_args()
    summary = os.path.join(a.refdir, "data_summary_used.yaml")
    labels = sorted(d for d in os.listdir(a.refdir) if os.path.isdir(os.path.join(a.refdir, d, "Universal")))
    if not labels:
        sys.exit(f"no case in {a.refdir}; run generate_reference.wls first")
    ok = True
    for label in labels:
        base = os.path.join(a.refdir, label)
        conv = os.path.join(base, "converted")
        shutil.rmtree(conv, ignore_errors=True)
        dicts = glob.glob(os.path.join(base, "Universal", "out_UV*dict_*.yaml"))
        print(f"=== {label}")
        if len(dicts) != 1:
            print(f"FAIL  expected one Universal dictionary, found {len(dicts)}")
            ok = False
            continue
        cmd = [a.python, CONVERTER, dicts[0], "-f", "both", "-o", conv, "--data-summary", summary]
        run = subprocess.run(cmd, capture_output=True, text=True)
        if run.returncode != 0:
            print(f"FAIL  convert_runcards.py exited with {run.returncode}:\n{run.stderr}")
            ok = False
            continue
        report = []
        for fmt in ("SMEFiT", "SMEFiTv2"):
            refs = sorted(glob.glob(os.path.join(base, fmt, f"{fmt}_runcard_*.yaml")))
            if fmt == "SMEFiTv2":
                refs += sorted(glob.glob(os.path.join(base, fmt, "InvarsFit_*.py")))
            if not refs:
                report.append(f"FAIL  match2fit wrote no {fmt} card")
                ok = False
            for ref in refs:
                c = os.path.join(conv, os.path.basename(ref))
                if not os.path.exists(c):
                    report.append(f"FAIL  {os.path.basename(ref)} was not written by the converter")
                    ok = False
                else:
                    ok &= compare_files(c, ref, report)
            extra = sorted(set(os.listdir(conv)) - {os.path.basename(r) for r in glob.glob(os.path.join(base, "SMEFiT*", "*"))})
            if fmt == "SMEFiTv2" and extra:
                report.append(f"FAIL  the converter wrote files match2fit did not: {extra}")
                ok = False
        # The SMEFiT format writes the same InvarsFit file as the Universal one.
        for inv in glob.glob(os.path.join(base, "Universal", "InvarsFit_*.py")):
            other = os.path.join(base, "SMEFiT", os.path.basename(inv))
            same = os.path.exists(other) and filecmp.cmp(inv, other, shallow=False)
            report.append(("ok    " if same else "FAIL  ") + f"{os.path.basename(inv)}: Universal and SMEFiT InvarsFit files "
                          + ("identical" if same else "differ"))
            ok &= same
        print("\n".join(report))
        if run.stderr.strip():
            print("  converter messages:\n    " + run.stderr.strip().replace("\n", "\n    "))
    print("\nALL OK" if ok else "\nSOME CHECKS FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
