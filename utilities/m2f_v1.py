"""Shared helpers for the match2fit -> old SMEFiT ("SMEFiT") card format.

This module is the Python form of what match2fit.wl writes with
"OutputFormat" -> "SMEFiT" (the "SMEFiT" branches of dictPrinterUVcoup and
dictPrinterUVmass, writeSMEFiTconstrain and uvCouplingPriors), the card of the
old SMEFiT (smefit_release). utilities/convert_runcards.py uses it to turn a
Universal dictionary into that card. Keep it in sync with match2fit.wl:
tests/runcard_converter/compare_with_match2fit.py checks that a converted card
is the card match2fit writes itself.

The card is

    Model name / UV Collection / UV model
    coefficients:   the non-zero WCs, each a 'constrain' list of terms in the
                    free parameters (UV couplings, or the heavy mass with
                    is_mass), then the free parameters with their prior range
    data block:     data_path, datasets, external_chi2, fit settings
    rge:            init_scale = 1000 x lightest UV mass (4000 for mass scans)

match2fit takes the datasets of the data block from data_summary.yaml of
smefit_database (downloaded when the package is loaded), with placeholder
paths; data_block_from_summary() writes the same block. Any other data block
can be given as a base runcard (base_text_from_file).
"""
from __future__ import annotations

import os
import re
import urllib.request

import yaml

from m2f_numbers import mma_to_string, num_to_yaml

__all__ = [
    "DATA_SUMMARY_URL", "MIN_NEG_POWER_COUPLING", "uv_coupling_priors", "card_text_from_universal",
    "card_file_name", "data_block_from_summary", "load_data_summary", "base_text_from_file", "set_use_quad",
]

DATA_SUMMARY_URL = "https://raw.githubusercontent.com/LHCfitNikhef/smefit_database/main/data_summary.yaml"
MIN_NEG_POWER_COUPLING = 0.001     # $minNegPowerCoupling of match2fit.wl
MASS_SCAN_INIT_SCALE = "4000.0"    # what match2fit writes in the rge block of the mass-scan cards

# The data block match2fit writes when data_summary.yaml can't be downloaded.
OFFLINE_DATASETS = [{"name": n, "order": "LO"} for n in (
    "LEP1_EWPOs_2006", "LEP_Bhabha_2013", "LEP_Brw_2013", "LEP_eeWW_182GeV", "LEP_eeWW_189GeV",
    "LEP_eeWW_198GeV", "LEP_eeWW_206GeV")]

_OOS = "/path/to/smefit_database/external_chi2/optimal_observables/interface_oos.py"
_DATA_BLOCK_TAIL = f"""external_chi2:
  OptimalWW161:
    path: {_OOS}
    scale: 161.00
  OptimalWW240:
    path: {_OOS}
    scale: 240.00
  OptimalWW365:
    path: {_OOS}
    scale: 365.00
  Optimaltt:
    path: {_OOS}
    scale: 365.00
maxiter: 10000
frac_remain: 0.001
lepsilon: 0.001
nlive: 1000
result_path: /path/to/your/results/
target_evidence_unc: 0.5
target_post_unc: 0.5
theory_path: /path/to/smefit_database/theory
use_quad: true
use_t0: false
use_theory_covmat: true
uv_couplings: true
"""
# Top-level keys the converter writes itself: a base runcard must not have them.
_OWN_KEYS = ("coefficients", "rge", "Model name", "UV Collection", "UV model")


# ----------------------------------------------------------------------------
# Data block
# ----------------------------------------------------------------------------
def load_data_summary(source: str | None = None, warn=print) -> tuple[list, str]:
    """The datasets of data_summary.yaml as [{name, order}], in the order of
    the file, and a description of where they came from.

    source is a path or URL; by default $SMEFIT_DATABASE/data_summary.yaml if
    that variable is set, else the URL match2fit downloads. If the download
    fails, the 7 LEP datasets match2fit uses offline are returned, with a warning.
    """
    tried = []
    if source is None:
        db = os.environ.get("SMEFIT_DATABASE")
        if db and os.path.exists(os.path.join(db, "data_summary.yaml")):
            source = os.path.join(db, "data_summary.yaml")
    sources = [source] if source else [DATA_SUMMARY_URL]
    for src in sources:
        try:
            if re.match(r"^https?://", src):
                with urllib.request.urlopen(src, timeout=30) as r:
                    text = r.read().decode("utf-8")
            else:
                with open(src, encoding="utf-8") as f:
                    text = f.read()
            data = yaml.safe_load(text)
        except Exception as e:                  # noqa: BLE001 (network, file, YAML)
            tried.append(f"{src}: {e}")
            continue
        if not isinstance(data, dict):
            tried.append(f"{src}: not a data_summary.yaml")
            continue
        out = []
        for group in data.values():             # the 'Info' line is not a list and is skipped, as in match2fit
            if not isinstance(group, list):
                continue
            for d in group:
                if not (isinstance(d, dict) and "name" in d and "order" in d):
                    raise ValueError(f"{src}: dataset entry {d!r} has no name or order")
                out.append({"name": str(d["name"]), "order": str(d["order"])})
        if not out:
            tried.append(f"{src}: no datasets")
            continue
        return out, src
    if source:
        raise OSError("cannot read the dataset list: " + "; ".join(tried))
    warn("WARNING: data_summary.yaml could not be downloaded (" + "; ".join(tried) + "). As match2fit does "
         "offline, the SMEFiT cards list only the 7 LEP datasets. Give --data-summary or set SMEFIT_DATABASE.")
    return list(OFFLINE_DATASETS), "offline LEP list of match2fit"


def data_block_from_summary(datasets: list) -> str:
    """The data block match2fit writes in its SMEFiT cards, for these datasets."""
    lines = ["data_path: /path/to/smefit_database/commondata_projections_L0", "datasets:"]
    for d in datasets:
        lines += [f"- name: {d['name']}", f"  order: {d['order']}"]
    return "\n".join(lines) + "\n" + _DATA_BLOCK_TAIL


def base_text_from_file(path: str) -> str:
    """The data block of a user's base runcard for the SMEFiT cards: the file
    without its leading comment lines. It must not have the keys the card
    writes itself (coefficients, rge, Model name, UV Collection, UV model)."""
    with open(path, encoding="utf-8") as f:
        text = f.read().replace("\r", "")
    lines = text.split("\n")
    while lines and (lines[0].startswith("#") or not lines[0].strip()):
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    if not lines:
        raise ValueError(f"the base runcard {path} is empty")
    bad = [ln.split(":")[0] for ln in lines if re.match(r"^(" + "|".join(map(re.escape, _OWN_KEYS)) + r")\s*:", ln)]
    if bad:
        raise ValueError(f"the base runcard {path} has the top-level key(s) {', '.join(bad)}, which the converter "
                         "writes in the card itself. Remove them from the base runcard.")
    try:
        yaml.safe_load("\n".join(lines))
    except yaml.YAMLError as e:
        raise ValueError(f"the base runcard {path} is not valid YAML: {e}") from None
    return "\n".join(lines) + "\n"


def set_use_quad(block: str, use_quad: bool) -> str:
    """Set the top-level use_quad of a data block (added if missing)."""
    val = "true" if use_quad else "false"
    if re.search(r"(?m)^use_quad\s*:", block):
        return re.sub(r"(?m)^use_quad\s*:.*$", f"use_quad: {val}", block)
    return block.rstrip("\n") + f"\nuse_quad: {val}\n"


# ----------------------------------------------------------------------------
# Coefficients
# ----------------------------------------------------------------------------
def uv_coupling_priors(params: list, wcs: dict, model: str = "", warn=print) -> list:
    """Prior range of each UV coupling (uvCouplingPriors): [-100, 100], or
    [0.001, 100] for a coupling with negative powers in some WC, which can't be
    scanned through 0."""
    powers = {p: set() for p in params}
    for terms in wcs.values():
        for _, pw in terms:
            for v, n in pw.items():
                if v in powers:
                    powers[v].add(n)
    neg = [p for p in params if powers[p] and min(powers[p]) < 0]
    if neg:
        odd = [p for p in neg if any(n % 2 for n in powers[p])]
        msg = (f"WARNING: in the model {model}, the UV coupling(s) {', '.join(neg)} appear with negative powers "
               f"in some WCs, so their prior range is restricted to [{MIN_NEG_POWER_COUPLING}, 100] instead of [-100, 100].")
        if odd:
            msg += (f" Some powers of {', '.join(odd)} are odd, so the branch with negative values of these "
                    "couplings is not covered by the fit.")
        warn(msg)
    return [(MIN_NEG_POWER_COUPLING, 100) if p in neg else (-100, 100) for p in params]


def _prior_text(x) -> str:
    """ToString of a prior bound: -100, 100, 0.001."""
    return str(x) if isinstance(x, int) else mma_to_string(x)


def constrain_lines(terms: list, params: list) -> list:
    """The constrain entries of a WC (writeSMEFiTconstrain): each term lists
    only the parameters that appear in it, the first one carrying the
    coefficient; a constant term is written with the first parameter at power 0."""
    lines = []
    for coef, powers in terms:
        present = [p for p in params if powers.get(p, 0) != 0] or [params[0]]
        first = present[0]
        lines += [f"    - {first}:", f"      - {num_to_yaml(coef)}", f"      - {powers.get(first, 0)}"]
        for p in present[1:]:
            lines += [f"      {p}:", "      - 1", f"      - {powers[p]}"]
    return lines


# ----------------------------------------------------------------------------
# Card
# ----------------------------------------------------------------------------
def card_text_from_universal(card, data_block: str, warn=print, extra_comments=()) -> str:
    """The SMEFiT card match2fit writes for the model of a Universal dictionary
    (a m2f_universal.UniversalCard), the spelling of the last digits of some
    coefficients aside (the Universal dictionary rounds the WCs to machine
    numbers before decomposing them, the SMEFiT writer after). data_block is
    data_block_from_summary(...) for match2fit's block, or a base runcard.
    extra_comments are written as comment lines on top (match2fit writes none)."""
    unknown = sorted({v for t in card.wcs.values() for _, p in t for v in p} - set(card.params))
    if unknown:
        raise ValueError(f"the WCs depend on {unknown}, which are not free parameters of the card")
    lines = [f"# {c}" for c in extra_comments]
    lines += [f"Model name: {card.model}", f"UV Collection: {card.collection}", f"UV model: {card.model}", "coefficients:"]
    for name, terms in card.wcs.items():
        if not terms:
            continue                              # vanishing WC: not written
        lines += [f"  {name}:", "    constrain:", *constrain_lines(terms, card.params), "    max: 100", "    min: -100"]
    if card.kind == "mass":
        for m in card.params:
            lines += [f"  {m}:", "    is_mass: true", "    min: 0.1", "    max: 300"]
        init = MASS_SCAN_INIT_SCALE
    else:
        for p, (lo, hi) in zip(card.params, uv_coupling_priors(card.params, card.wcs, card.model, warn=warn)):
            lines += [f"  {p}:", f"    min: {_prior_text(lo)}", f"    max: {_prior_text(hi)}"]
        init = mma_to_string(1000.0 * min(card.mass_values))
    text = "\n".join(lines) + "\n" + data_block.rstrip("\n") + "\n"
    text += f"rge:\n init_scale: {init}\n obs_scale: dynamic\n smeft_accuracy: integrate\n yukawa: top\n adm_QCD: False\n"
    return text


def card_file_name(card) -> str:
    """Name match2fit gives the SMEFiT card of the model of a UniversalCard."""
    if card.kind == "mass":
        return f"SMEFiT_runcard_MassScan_{card.collection}_Mod_{card.model}_UVcoup_{card.uvcoup}_{card.loop}.yaml"
    return f"SMEFiT_runcard_{card.collection}_Mod_{card.model}_Mass_{card.mass_string}_{card.loop}.yaml"
