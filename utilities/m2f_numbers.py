"""Numbers as match2fit (Mathematica) spells them in its cards.

The card writers of match2fit.wl print machine reals with three functions:

    numToYAML[x]  ToString[InputForm[x]] with "*^-" -> "e-" and "*^" -> "e+"
                  (coefficients of the Universal dictionaries and of the
                  SMEFiT cards: 0.25, 1., 0.00002194921269514923, 4.3e-7, 1.e+6)
    v2Num[x]      numToYAML of a machine real with a digit after the dot
                  (SMEFiTv2 cards: 1.0, 1.0e-6, 100.0)
    ToString[x]   OutputForm, 6 significant digits (init_scale of the SMEFiT
                  cards: 10000., 2500., 1234.57)

This module reproduces them, so that the Python converters write the same text
as match2fit. The rules, checked against Mathematica 14.2 by
tests/runcard_converter/test_number_format.py on the fixture written by
tests/runcard_converter/mma_number_fixture.wls:

  * InputForm uses the shortest digits that give the number back, the same
    digits as Python's repr;
  * it is positional for 1e-5 <= |x| < 1e6 and d.ddd*^n otherwise;
  * the mantissa always has a dot: 100., 1.*^-6, 0.;
  * OutputForm rounds to 6 significant digits and drops trailing zeros (see
    mma_to_string for its exact ties).

PyYAML (YAML 1.1) reads all these spellings as floats, since the exponent
always has a sign and the mantissa a dot.
"""
from __future__ import annotations

import math
import re
from decimal import ROUND_HALF_UP, Decimal

__all__ = [
    "mma_input_form",
    "num_to_yaml",
    "v2_num",
    "mma_to_string",
    "parse_number",
    "is_integer_token",
]


def _shortest_digits(x: float) -> tuple[str, int]:
    """Digits and exponent of |x| > 0: |x| = 0.D... with the first digit of D
    at the power returned, i.e. |x| = D[0].D[1:] x 10**E. Shortest round-trip
    digits (Python repr), without trailing zeros."""
    sign, digits, exp = Decimal(repr(abs(x))).as_tuple()
    digits = list(digits)
    while len(digits) > 1 and digits[-1] == 0:
        digits.pop()
        exp += 1
    d = "".join(map(str, digits)).lstrip("0") or "0"
    # value = int(d) * 10**exp; the first digit sits at 10**(len(d)-1+exp)
    return d, len(d) - 1 + exp


def _positional(d: str, e: int) -> str:
    """Digits d with the first one at 10**e, written without exponent and
    always with a dot (Mathematica style: 100., 0.25, 0.00002)."""
    if e >= 0:
        int_part = d[: e + 1].ljust(e + 1, "0")
        return int_part + "." + d[e + 1:]
    return "0." + "0" * (-e - 1) + d


def _check_real(x) -> float:
    if isinstance(x, bool):
        raise TypeError(f"{x!r} is not a number")
    x = float(x)
    if not math.isfinite(x):
        raise ValueError(f"non-finite number {x!r} cannot be written in a card")
    return x


def mma_input_form(x) -> str:
    """ToString[InputForm[x]] for a machine real x."""
    x = _check_real(x)
    if x == 0.0:
        return "0."
    d, e = _shortest_digits(x)
    body = _positional(d, e) if -5 <= e <= 5 else f"{d[0]}.{d[1:]}*^{e}"
    return ("-" if x < 0 else "") + body


def num_to_yaml(x) -> str:
    """numToYAML[x] of match2fit.wl: the spelling of the coefficients in the
    Universal dictionaries and SMEFiT cards."""
    s = mma_input_form(x)
    return s.replace("*^-", "e-").replace("*^", "e+")


def v2_num(x) -> str:
    """v2Num[x] of match2fit.wl: the spelling of every number in the SMEFiTv2
    cards (numToYAML with a digit after the dot)."""
    s = num_to_yaml(x)
    if s.endswith("."):
        s += "0"
    return s.replace(".e", ".0e")


def mma_to_string(x) -> str:
    """ToString[x] (OutputForm) of a machine real, as match2fit writes the
    init_scale of the SMEFiT cards: 6 significant digits.

    The digits are those of x written with 16 significant digits, rounded half
    up to 6. This is Mathematica's result except for some exact ties at the 6th
    digit (about 7% of the ties of the test fixture), where Mathematica's
    rounding follows no fixed-precision rule; init_scale (1000 x the lightest
    mass) never is one.
    Only the positional range 1e-5 <= |x| < 1e6 is supported: Mathematica writes
    the others on two lines (1. 10^6), which no card should contain."""
    x = _check_real(x)
    if x == 0.0:
        return "0."
    d16 = Decimal(f"{abs(x):.15e}")
    _, digits, exp = d16.quantize(Decimal(1).scaleb(d16.adjusted() - 5), rounding=ROUND_HALF_UP).normalize().as_tuple()
    d = "".join(map(str, digits))
    e = len(d) - 1 + exp
    if not -5 <= e <= 5:
        raise ValueError(f"{x!r} is outside the range 1e-5 <= |x| < 1e6 that "
                         "Mathematica's OutputForm writes on one line")
    return ("-" if x < 0 else "") + _positional(d, e)


_NUMBER_RE = re.compile(r"^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$")


def parse_number(text: str) -> float:
    """A number as match2fit writes it in a Universal dictionary or card:
    1., 0., -0.375, 4.336769502183107e-7, 1.e+6, and also the Mathematica
    exponent 1.5*^-7 of older files."""
    s = str(text).strip().replace("*^", "e")
    if not _NUMBER_RE.match(s):
        raise ValueError(f"{text!r} is not a number")
    return float(s)


def is_integer_token(text: str) -> bool:
    """True for an integer as Mathematica prints it (10, -3), False for a real
    (10., 2.5, 1.e+3). match2fit prints integer and real masses differently."""
    return re.fullmatch(r"[-+]?\d+", str(text).strip()) is not None
