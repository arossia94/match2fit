"""Reader of the match2fit Universal dictionaries ("OutputFormat" -> "Universal").

match2fit writes two kinds of Universal dictionary (dictPrinterUVcoup and
dictPrinterUVmass in match2fit.wl):

  out_UV_dict_Coll_<collection>_Mod_<model>_Mass_<mass>_<loop>.yaml
      UV-coupling scan: the WCs as polynomials (negative powers allowed) in the
      UV couplings, at fixed heavy mass(es) "m";
  out_UV_MasScan_dict_Coll_<collection>_Mod_<model>_Mass_1_<loop>.yaml
      mass scan: the WCs as polynomials in the heavy mass m, with the UV
      couplings fixed to "UV couplings value".

Each WC is written as  cXXX : [{p1: [coefficient, n1], p2: [1, n2], ...}, ...]
with one {...} per term; every term lists every parameter, the first one
carrying the numerical coefficient. Some information is only in comments (the
loop order, the matching results file, the export date) and some headers are
not safe YAML (a model called 23 would be read as an integer, a coupling
called n as a bool), so the file is read line by line here rather than with
yaml.safe_load.

read_universal() returns a UniversalCard with everything the SMEFiT and
SMEFiTv2 writers (m2f_v1.py, m2f_v2.py) need to print the same card as
match2fit would with "OutputFormat" -> "SMEFiT" or "SMEFiTv2".
"""
from __future__ import annotations

import os
import re
from collections import OrderedDict
from dataclasses import dataclass, field

from m2f_numbers import is_integer_token, parse_number

__all__ = ["UniversalCard", "UniversalFormatError", "read_universal", "is_universal_file", "UNIVERSAL_GLOBS"]

UNIVERSAL_GLOBS = ("out_UV_dict_*.yaml", "out_UV_MasScan_dict_*.yaml")
_FILE_RE = re.compile(r"^out_UV_(?P<mass>MasScan_)?dict_Coll_(?P<coll>.+)_Mod_(?P<model>.+)_Mass_(?P<mstr>[^_]+)_(?P<loop>Tree|1Loop)\.yaml$")
_HEADER_RE = re.compile(r"^(?P<key>UV Collection|UV model|Model name|UV couplings value|UV couplings|UV masses|Fixed couplings|m)\s*:\s*(?P<val>.*?)\s*$")
_COMMENT_RE = re.compile(r"^#\s*(?P<key>Loop level of the results|Matching results address|Export date)\s*:\s*(?P<val>.*?)\s*$")
_WC_RE = re.compile(r"^(?P<name>c[^\s:]*)\s*:\s*(?P<val>\[.*\])\s*$")
_TERM_RE = re.compile(r"\{([^{}]*)\}")
_ENTRY_RE = re.compile(r"\s*(?P<var>[^\s:{},\[\]]+)\s*:\s*(?:\[(?P<pair>[^\[\]]*)\]|(?P<bare>[^,\[\]{}]+))\s*(?:,|$)")


class UniversalFormatError(ValueError):
    """The file is not a Universal dictionary match2fit could have written."""


@dataclass
class UniversalCard:
    path: str
    kind: str                         # "uv" (UV-coupling scan) or "mass" (mass scan)
    collection: str
    model: str
    loop: str                         # "Tree" or "1Loop"
    params: list                      # free parameters: UV couplings, or the mass name(s)
    wcs: "OrderedDict[str, list]"     # SMEFiT name "O..." -> [(coefficient, {param: power != 0})]
    wc_names: list                    # every WC of the file, zero ones included, as "O..."
    mass_tokens: list = field(default_factory=list)   # UV scan: the masses as written ("10", "2.5", "3.")
    uv_masses: list = field(default_factory=list)     # names of the heavy masses of the model
    fixed_couplings: list = field(default_factory=list)  # mass scan: the UV couplings set to uvcoup
    uvcoup: str = ""                  # mass scan: the value of the UV couplings, as written
    address: str = ""                 # matching results file
    export_date: str = ""
    notes: list = field(default_factory=list)          # things worth telling the user, not errors

    # ------------------------------------------------------------------ masses
    @property
    def mass_values(self) -> list:
        return [parse_number(t) for t in self.mass_tokens]

    @property
    def mass_is_list(self) -> bool:
        """More than one mass given: match2fit then names the cards with the
        integer parts of the masses and lists them in the titles."""
        return len(self.mass_tokens) > 1

    @property
    def mass_string(self) -> str:
        """The <mass> part of the card names, massString of massHandler: the mass
        as written for one mass, the integer parts of the masses one after the
        other for several (3, 4.5, 2.5 -> 342)."""
        if self.kind == "mass":
            return "1"
        if not self.mass_is_list:
            return self.mass_tokens[0]
        return "".join(str(int(v)) for v in self.mass_values)

    def mass_py(self, num) -> list:
        """The masses as match2fit's pyNum writes them (integers as such, reals
        with num, i.e. v2Num)."""
        return [t if is_integer_token(t) else num(parse_number(t)) for t in self.mass_tokens]

    # ------------------------------------------------------------------ model dict of m2f_v2
    def to_model(self) -> dict:
        """The model in the representation of m2f_v2 (see its docstring)."""
        return {
            "kind": self.kind,
            "params": list(self.params),
            "wcs": OrderedDict((k, list(v)) for k, v in self.wcs.items()),
            "mass": self.mass_values if self.mass_is_list else (self.mass_values[0] if self.mass_tokens else None),
            "meta": {"Model name": self.model, "UV Collection": self.collection, "UV model": self.model},
            "uv_coupling_value": self.uvcoup or None,
        }


def is_universal_file(path: str) -> bool:
    return _FILE_RE.match(os.path.basename(path)) is not None


def _name_list(text: str, what: str, path: str) -> list:
    t = text.strip()
    if not (t.startswith("[") and t.endswith("]")):
        raise UniversalFormatError(f"{path}: '{what}' should be a list [a, b, ...], got {text!r}")
    inner = t[1:-1].strip()
    return [s.strip() for s in inner.split(",")] if inner else []


def _mass_tokens(text: str, path: str) -> list:
    """'10 # TeV', '[3, 4.5, 2.5] # TeV' or, in older files, '{3., 4.5, 2.5}'."""
    t = text.split("#", 1)[0].strip()
    if t[:1] in "[{":
        if t[-1:] not in "]}":
            raise UniversalFormatError(f"{path}: cannot read the mass 'm : {text}'")
        toks = [s.strip() for s in t[1:-1].split(",") if s.strip()]
    else:
        toks = [t]
    for s in toks:
        try:
            if parse_number(s) <= 0:
                raise ValueError
        except ValueError:
            raise UniversalFormatError(f"{path}: the mass {s!r} is not a positive number") from None
    if not toks:
        raise UniversalFormatError(f"{path}: no mass in 'm : {text}'")
    return toks


def _parse_terms(name: str, text: str, path: str) -> list:
    """[{p1: [a, n1], p2: [1, n2]}, ...] -> [(coefficient, {param: power})], with
    the zero terms dropped (a vanishing WC is written as one zero term)."""
    inner = text.strip()[1:-1]
    groups = _TERM_RE.findall(inner)
    if not groups and inner.strip():
        raise UniversalFormatError(f"{path}: cannot read the terms of {name}: {text[:120]}")
    if _TERM_RE.sub("", inner).replace(",", "").strip():
        raise UniversalFormatError(f"{path}: unexpected text between the terms of {name}: {text[:120]}")
    terms = []
    for g in groups:
        coef, powers, pos = 1.0, {}, 0
        g = g.strip()
        while pos < len(g):
            m = _ENTRY_RE.match(g, pos)
            if not m or m.end() == pos:
                raise UniversalFormatError(f"{path}: cannot read the term {{{g}}} of {name}")
            pos = m.end()
            if m.group("pair") is not None:
                parts = [s.strip() for s in m.group("pair").split(",")]
                if len(parts) != 2:
                    raise UniversalFormatError(f"{path}: {name}: '{m.group('var')}: [{m.group('pair')}]' should be [coefficient, power]")
                a, n = parts
            else:
                a, n = m.group("bare"), "1"
            try:
                a, nf = parse_number(a), parse_number(n)
            except ValueError as e:
                raise UniversalFormatError(f"{path}: {name}: {e}") from None
            if nf != int(nf):
                raise UniversalFormatError(f"{path}: {name}: non-integer power {n} of {m.group('var')}")
            coef *= a
            if int(nf):
                var = m.group("var")
                powers[var] = powers.get(var, 0) + int(nf)
        powers = {k: v for k, v in powers.items() if v}
        if coef != 0.0:
            terms.append((coef, powers))
    return terms


def read_universal(path: str, text: str | None = None) -> UniversalCard:
    """Read a Universal dictionary written by match2fit (UV-coupling or mass scan)."""
    if text is None:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    head, comments, wc_lines = {}, {}, []
    first_comment = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        if not line.strip():
            continue
        if line.startswith("#"):
            if not first_comment:
                first_comment = line
            m = _COMMENT_RE.match(line)
            if m:
                comments[m.group("key")] = m.group("val")
            continue
        m = _WC_RE.match(line)
        if m:
            wc_lines.append((m.group("name"), m.group("val")))
            continue
        m = _HEADER_RE.match(line)
        if m:
            head[m.group("key")] = m.group("val")
            continue
        raise UniversalFormatError(f"{path}: unexpected line in a Universal dictionary: {line[:120]}")

    fm = _FILE_RE.match(os.path.basename(path))
    is_mass = "Fixed couplings" in head or "in terms of UV masses" in first_comment or bool(fm and fm.group("mass"))
    collection = head.get("UV Collection") or (fm.group("coll") if fm else "")
    model = head.get("Model name") or head.get("UV model") or (fm.group("model") if fm else "")
    if not collection or not model:
        raise UniversalFormatError(f"{path}: no 'UV Collection' or 'Model name'")
    loop = comments.get("Loop level of the results") or (fm.group("loop") if fm else "")
    if loop not in ("Tree", "1Loop"):
        raise UniversalFormatError(f"{path}: unknown loop order {loop!r} (expected Tree or 1Loop)")
    if not wc_lines:
        raise UniversalFormatError(f"{path}: no WC (lines 'cXXX : [...]') found")

    wcs, wc_names = OrderedDict(), []
    for name, val in wc_lines:
        oname = "O" + name[1:]
        if oname in wcs:
            raise UniversalFormatError(f"{path}: the WC {name} appears twice")
        wc_names.append(oname)
        wcs[oname] = _parse_terms(name, val, path)

    used = []
    for terms in wcs.values():
        for _, p in terms:
            used += [v for v in p if v not in used]
    card = UniversalCard(path=path, kind="mass" if is_mass else "uv", collection=collection, model=model,
                         loop=loop, params=[], wcs=wcs, wc_names=wc_names,
                         address=comments.get("Matching results address", ""),
                         export_date=comments.get("Export date", ""))
    if is_mass:
        # The parameter of the terms is the heavy mass, named m by match2fit.
        card.fixed_couplings = _name_list(head["Fixed couplings"], "Fixed couplings", path) if "Fixed couplings" in head else []
        card.uv_masses = _name_list(head["UV couplings"], "UV couplings", path) if "UV couplings" in head else []
        card.uvcoup = head.get("UV couplings value", "").strip()
        if not card.uvcoup:
            raise UniversalFormatError(f"{path}: mass scan without 'UV couplings value'")
        card.params = used or ["m"]
    else:
        if "UV couplings" not in head:
            raise UniversalFormatError(f"{path}: no 'UV couplings' list")
        card.params = _name_list(head["UV couplings"], "UV couplings", path)
        card.uv_masses = _name_list(head["UV masses"], "UV masses", path) if "UV masses" in head else []
        unknown = [v for v in used if v not in card.params]
        if unknown:
            raise UniversalFormatError(f"{path}: the WCs depend on {unknown}, which are not in 'UV couplings'")
        if not card.params:
            raise UniversalFormatError(f"{path}: 'UV couplings' is empty")
        if "m" not in head:
            raise UniversalFormatError(f"{path}: no heavy mass 'm'")
        card.mass_tokens = _mass_tokens(head["m"], path)
    if fm:
        for what, in_name, in_file in [("collection", fm.group("coll"), card.collection),
                                       ("mass", fm.group("mstr"), card.mass_string),
                                       ("loop order", fm.group("loop"), card.loop)]:
            if in_name != in_file:
                card.notes.append(f"the file name says {what} {in_name}, the file {in_file}; the cards are named after the file contents")
    return card
