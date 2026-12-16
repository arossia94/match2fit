"""utilities/m2f_numbers.py writes numbers exactly as match2fit (Mathematica) does.

The reference is number_fixture.tsv, written by mma_number_fixture.wls with
Mathematica: numToYAML, v2Num and ToString of about 2000 machine reals (edges of
the notation switches, rounding ties, random magnitudes from 1e-30 to 1e30).

Run from the repository root (no Mathematica needed):
    python3 -m unittest discover -s tests/runcard_converter -v
"""
import math
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "utilities"))
import m2f_numbers as N  # noqa: E402

FIXTURE = os.path.join(HERE, "number_fixture.tsv")


def load_fixture():
    rows = []
    with open(FIXTURE, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not line or line.startswith("#"):
                continue
            m, e, yaml_s, v2_s, out_s = line.split("\t")
            rows.append((math.ldexp(int(m), int(e)), yaml_s, v2_s, out_s))
    return rows


class TestAgainstMathematica(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = load_fixture()

    def test_fixture_is_large(self):
        self.assertGreater(len(self.rows), 1000)

    def test_num_to_yaml(self):
        bad = [(x, want, N.num_to_yaml(x)) for x, want, _, _ in self.rows if N.num_to_yaml(x) != want]
        self.assertEqual(bad[:10], [], f"{len(bad)} numbers spelled differently from numToYAML")

    def test_v2_num(self):
        bad = [(x, want, N.v2_num(x)) for x, _, want, _ in self.rows if N.v2_num(x) != want]
        self.assertEqual(bad[:10], [], f"{len(bad)} numbers spelled differently from v2Num")

    def test_to_string(self):
        """Same text as ToString, except for some exact ties at the 6th digit,
        where Mathematica's rounding has no simple rule (see mma_to_string)."""
        bad, ties = [], []
        for x, _, _, want in self.rows:
            if want == "NA":
                with self.assertRaises(ValueError, msg=f"{x!r} should be refused (two-line OutputForm)"):
                    N.mma_to_string(x)
                continue
            got = N.mma_to_string(x)
            if got != want:
                tail = f"{abs(x):.15e}".split("e")[0].replace(".", "")[6:]
                (ties if tail in ("5" + "0" * 9, "4" + "9" * 9) else bad).append((x, want, got))
        self.assertEqual(bad, [], f"{len(bad)} numbers that are not ties spelled differently from ToString")
        n_ties = sum(1 for x, *_ in self.rows if f"{abs(x):.15e}".split("e")[0].replace(".", "")[6:] in ("5" + "0" * 9, "4" + "9" * 9))
        self.assertLess(len(ties), 0.25 * max(n_ties, 1), f"ties spelled differently from ToString: {ties[:5]}")

    def test_round_trip(self):
        """What match2fit writes reads back as the same float, also in the
        Mathematica spellings of older files."""
        for x, yaml_s, v2_s, _ in self.rows:
            self.assertEqual(N.parse_number(yaml_s), x)
            self.assertEqual(N.parse_number(v2_s), x)
            self.assertEqual(N.parse_number(yaml_s.replace("e", "*^")), x)


class TestParsing(unittest.TestCase):
    def test_parse_number(self):
        for s, x in [("1.", 1.0), ("0.", 0.0), ("-0.375", -0.375), ("1.e+6", 1e6), ("1.5*^-7", 1.5e-7),
                     ("2.5e7", 2.5e7), ("+3", 3.0), (" 0.25 ", 0.25)]:
            self.assertEqual(N.parse_number(s), x)
        for s in ["", "abc", "1..2", "1e", "Complex(1,2)", "1`16"]:
            with self.assertRaises(ValueError):
                N.parse_number(s)

    def test_integer_tokens(self):
        self.assertTrue(N.is_integer_token("10"))
        self.assertTrue(N.is_integer_token("-3"))
        for s in ["10.", "2.5", "1.e+3", "x"]:
            self.assertFalse(N.is_integer_token(s))

    def test_refuses_non_finite(self):
        for x in [float("nan"), float("inf"), -float("inf")]:
            with self.assertRaises(ValueError):
                N.num_to_yaml(x)
        with self.assertRaises(TypeError):
            N.num_to_yaml(True)


if __name__ == "__main__":
    unittest.main()
