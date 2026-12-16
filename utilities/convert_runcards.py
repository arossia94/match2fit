"""Convert match2fit Universal dictionaries into SMEFiT and/or SMEFiTv2 run cards.

match2fit writes a model in one of three output formats ("OutputFormat"):
"Universal" (the dictionaries out_UV_dict_*.yaml and out_UV_MasScan_dict_*.yaml),
"SMEFiT" (run card of the old SMEFiT) and "SMEFiTv2" (run card of the new SMEFiT).
This script turns Universal dictionaries into the cards of the other two
formats, without Mathematica: the card is the one match2fit writes for the
same model and options, up to the "Export date" comment and the last digits of
a few coefficients (see tests/runcard_converter/README.md).

For each dictionary it writes, with the names match2fit uses,
  SMEFiT     SMEFiT_runcard_<coll>_Mod_<model>_Mass_<mass>_<loop>.yaml
             SMEFiT_runcard_MassScan_<coll>_Mod_<model>_UVcoup_<g>_<loop>.yaml
  SMEFiTv2   SMEFiTv2_runcard_<coll>_Mod_<model>_Mass_<mass>_<loop>.yaml
             SMEFiTv2_runcard_MassScan_<coll>_Mod_<model>_UVcoup_<g>_<loop>.yaml
             and, for a UV-coupling scan whose InvarsFit_*.py file sits next to
             the dictionary, the SMEFiTv2 version of that file.
The InvarsFit file of the SMEFiT format is the one written with the dictionary.

Data blocks (datasets, paths, fit settings):
  SMEFiT     the block match2fit writes: placeholder paths and every dataset of
             data_summary.yaml of smefit_database (--data-summary, else
             $SMEFIT_DATABASE/data_summary.yaml, else downloaded from GitHub as
             match2fit does), or the block of your base runcard (--smefit-base);
  SMEFiTv2   the base runcard (--base, default utilities/base_runcard_FCCee_v2.yaml,
             the default of match2fit's option "SMEFiTBaseRuncard").

Examples:
  python utilities/convert_runcards.py sample_cards/Granada_collection/UV_scans -f SMEFiTv2 -o cards_v2
  python utilities/convert_runcards.py out_UV_dict_Coll_X_Mod_Y_Mass_1_Tree.yaml -f both --eft-order NHO
"""
from __future__ import annotations

import argparse
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import m2f_v1 as V1  # noqa: E402
import m2f_v2 as V2  # noqa: E402
from m2f_universal import UNIVERSAL_GLOBS, UniversalFormatError, read_universal  # noqa: E402

DEFAULT_V2_BASE = os.path.join(HERE, "base_runcard_FCCee_v2.yaml")
FORMATS = {"SMEFiT": ("SMEFiT",), "SMEFiTv2": ("SMEFiTv2",), "both": ("SMEFiT", "SMEFiTv2")}


class ConversionError(Exception):
    pass


def find_inputs(paths: list) -> list:
    """The Universal dictionaries among paths; directories are searched recursively."""
    found = []
    for p in paths:
        if os.path.isdir(p):
            hits = sorted({f for g in UNIVERSAL_GLOBS for f in glob.glob(os.path.join(p, "**", g), recursive=True)})
            if not hits:
                print(f"NOTE: no Universal dictionary (out_UV_dict_*.yaml, out_UV_MasScan_dict_*.yaml) in {p}", file=sys.stderr)
            found += hits
        elif os.path.isfile(p):
            found.append(p)
        else:
            raise ConversionError(f"{p}: no such file or directory")
    seen, out = set(), []
    for f in found:
        k = os.path.normcase(os.path.abspath(f))
        if k not in seen:
            seen.add(k)
            out.append(f)
    return out


class Converter:
    def __init__(self, args):
        self.args = args
        self.formats = FORMATS[args.format]
        self.written = {}            # normalised output path -> input that produced it
        self.v2_base = None
        self.v1_block = None
        if "SMEFiTv2" in self.formats:
            self.v2_base = V2.strip_base_comments(_read(args.base))
            bad = [k for k in ("coefficients", "rge", "meta", "actions_", "ultranest_settings", "chi2_scan_settings")
                   if _has_top_key(self.v2_base, k)]
            if bad:
                raise ConversionError(f"the base runcard {args.base} has the top-level key(s) {', '.join(bad)}, which "
                                      "the SMEFiTv2 card writes itself. Remove them from the base runcard.")
            if args.eft_order:
                self.v2_base = V1.set_use_quad(self.v2_base, args.eft_order == "HO")
        if "SMEFiT" in self.formats:
            if args.smefit_base:
                try:
                    self.v1_block = V1.base_text_from_file(args.smefit_base)
                except (OSError, ValueError) as e:
                    raise ConversionError(str(e)) from None
                self.v1_source = args.smefit_base
            else:
                try:
                    datasets, src = V1.load_data_summary(args.data_summary, warn=_warn)
                except (OSError, ValueError) as e:
                    raise ConversionError(str(e)) from None
                self.v1_block = V1.data_block_from_summary(datasets)
                self.v1_source = f"{len(datasets)} datasets of {src}"
                print(f"NOTE: SMEFiT data block: {self.v1_source}", file=sys.stderr)
            if args.eft_order:
                self.v1_block = V1.set_use_quad(self.v1_block, args.eft_order == "HO")

    def out_dir(self, src: str) -> str:
        return self.args.outdir or os.path.dirname(os.path.abspath(src))

    def _check_destination(self, path: str, src: str, inputs: set):
        key = os.path.normcase(os.path.abspath(path))
        if key in inputs:
            raise ConversionError(f"{path} is one of the input files; choose another output directory with -o")
        if key in self.written:
            raise ConversionError(f"{path} was already written from {self.written[key]} in this run "
                                  "(two dictionaries of the same model?)")
        if os.path.exists(path) and not self.args.overwrite:
            raise ConversionError(f"{path} exists; use --overwrite to replace it")

    def _write(self, path: str, text: str, src: str):
        self.written[os.path.normcase(os.path.abspath(path))] = src
        if self.args.dry_run:
            print(f"would write {path}")
            return
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        print(f"wrote {path}")

    def convert(self, src: str, inputs: set):
        try:
            card = read_universal(src)
        except (OSError, UnicodeDecodeError, UniversalFormatError) as e:
            raise ConversionError(str(e)) from None
        for n in card.notes:
            print(f"NOTE: {src}: {n}", file=sys.stderr)
        warn = lambda s: _warn(f"{os.path.basename(src)}: {s}")  # noqa: E731
        provenance = [f"Converted from {os.path.basename(src)} by utilities/convert_runcards.py"]
        outdir = self.out_dir(src)
        # Build every file and check every destination before writing any, so a
        # model that can't be converted leaves no partial output.
        todo = []
        try:
            if "SMEFiT" in self.formats:
                todo.append((V1.card_file_name(card), V1.card_text_from_universal(card, self.v1_block, warn=warn,
                                                                                    extra_comments=provenance)))
            if "SMEFiTv2" in self.formats:
                text = V2.card_text_from_universal(card, self.v2_base, warn=warn, extra_comments=provenance)
                if self.args.action:
                    text = _replace_actions(text, self.args.action)
                todo.append((V2.card_file_name(card), text))
                if card.kind == "uv" and not self.args.no_invars:
                    old = os.path.join(os.path.dirname(os.path.abspath(src)), V2.invars_file_name(card))
                    if os.path.isfile(old):
                        dest = os.path.join(outdir, V2.invars_file_name(card))
                        if os.path.normcase(os.path.abspath(dest)) == os.path.normcase(old):
                            print(f"NOTE: {src}: the SMEFiTv2 InvarsFit file has the name of the one next to the "
                                  "dictionary, which is kept; give an output directory with -o to write it.", file=sys.stderr)
                        else:
                            todo.append((V2.invars_file_name(card), V2.invarsfit_v2_text(_read(old), card)))
        except ValueError as e:
            raise ConversionError(f"{src}: {e}") from None
        dests = [(os.path.join(outdir, name), text) for name, text in todo]
        for path, _ in dests:
            self._check_destination(path, src, inputs)
        for path, text in dests:
            self._write(path, text, src)


def _read(path: str) -> str:
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError as e:
        raise ConversionError(f"cannot read {path}: {e}") from None


def _has_top_key(text: str, key: str) -> bool:
    return any(line.split(":")[0].rstrip() == key and not line.startswith((" ", "#", "-")) for line in text.splitlines())


def _replace_actions(text: str, action: str) -> str:
    lines, out, skip = text.split("\n"), [], False
    for line in lines:
        if line.startswith("actions_:"):
            out += ["actions_:", f"  - {action}"]
            skip = True
            continue
        if skip and line.startswith("  - "):
            continue
        skip = False
        out.append(line)
    return "\n".join(out)


def _warn(msg: str):
    print(msg, file=sys.stderr)


def build_parser():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="Universal dictionaries, or directories searched recursively for them")
    ap.add_argument("-f", "--format", choices=sorted(FORMATS), default="both",
                    help="card format(s) to write (default: %(default)s)")
    ap.add_argument("-o", "--outdir", default=None, help="output directory (default: next to each dictionary)")
    ap.add_argument("--base", default=DEFAULT_V2_BASE,
                    help="base runcard of the SMEFiTv2 cards: data_path, datasets, external_chi2, ... (default: %(default)s)")
    ap.add_argument("--smefit-base", default=None,
                    help="base runcard whose data block goes into the SMEFiT cards instead of match2fit's")
    ap.add_argument("--data-summary", default=None,
                    help="path or URL of smefit_database's data_summary.yaml for match2fit's SMEFiT data block "
                         "(default: $SMEFIT_DATABASE/data_summary.yaml, else downloaded from GitHub)")
    ap.add_argument("--eft-order", choices=["HO", "NHO"], default=None,
                    help="HO: use_quad true, NHO: use_quad false (default: as in the data block)")
    ap.add_argument("--action", default=None,
                    help="action of the SMEFiTv2 cards instead of run_ultranest_fit / mass_scan_table")
    ap.add_argument("--no-invars", action="store_true", help="do not convert the InvarsFit files")
    ap.add_argument("--overwrite", action="store_true", help="replace existing cards")
    ap.add_argument("--dry-run", action="store_true", help="only list the files that would be written")
    return ap


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    try:
        inputs = find_inputs(args.inputs)
        conv = Converter(args)
    except ConversionError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 2
    if not inputs:
        print("ERROR: no Universal dictionary to convert", file=sys.stderr)
        return 2
    input_keys = {os.path.normcase(os.path.abspath(p)) for p in inputs}
    failed = 0
    for src in inputs:
        try:
            conv.convert(src, input_keys)
        except ConversionError as e:
            failed += 1
            print(f"ERROR: {e}", file=sys.stderr)
    if failed:
        print(f"ERROR: {failed} of {len(inputs)} dictionaries could not be converted", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
