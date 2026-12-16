"""Unit tests of the Universal -> SMEFiT / SMEFiTv2 converter (utilities/convert_runcards.py).

No Mathematica and no network needed. Run from the repository root:
    python3 -m unittest discover -s tests/runcard_converter -v

compare_with_match2fit.py checks the same code end to end against the cards
match2fit writes itself (it needs Mathematica to print the reference cards).
"""
import contextlib
import glob
import io
import os
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
UTIL = os.path.join(REPO, "utilities")
sys.path.insert(0, UTIL)
import convert_runcards as C  # noqa: E402
import m2f_v1 as V1  # noqa: E402
import m2f_v2 as V2  # noqa: E402
from m2f_universal import UniversalFormatError, read_universal  # noqa: E402

SUMMARY = textwrap.dedent("""\
    Info: two groups for the tests
    LEP:
      - {name: LEP1_EWPOs_2006, order: LO, allowed_orders: [LO]}
    FCCee_240:
      - {name: FCCee_ww_240, order: LO, allowed_orders: [LO]}
      - {name: FCCee_zh_240, order: NLO_QCD, allowed_orders: [LO, NLO_QCD]}
    """)

UV_DICT = textwrap.dedent("""\
    # UV dictionary with WCs in terms of UV variables
    # ~~~~~~~~~~~~~~~~~~~~~~
    UV Collection : TestColl
    UV model : 23
    Model name : 23
    # ~~~~~~~~~~~~~~~~~~~~~~
    UV couplings : [gX, n]
    UV masses : [MX]
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Loop level of the results : Tree
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Setting of the UV mass in TeV:
    m : 2.5 # TeV
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Expressions for all the WCs in SMEFiT basis
    cpG : [{gX: [0.,0],n: [1,0]}]
    cpBox : [{gX: [-0.375,2],n: [1,0]}]
    cpD : [{gX: [0.25,1],n: [1,1]},{gX: [1.5e-7,0],n: [1,2]}]
    ctp : [{gX: [0.00002194921269514923,0],n: [1,0]}]
    cpW : [{gX: [2.,0],n: [1,0]},{gX: [-1.,-2],n: [1,0]}]
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Miscellaneous information
    # Matching results address: /x/MatchingResult.dat
    # Export date: Tue 16 Dec 2026 10:00:00
    """)

MASS_DICT = textwrap.dedent("""\
    # UV dictionary with WCs in terms of UV masses
    # ~~~~~~~~~~~~~~~~~~~~~~
    UV Collection : TestColl
    UV model : Phi
    Model name : Phi
    # ~~~~~~~~~~~~~~~~~~~~~~
    Fixed couplings : [lamPhi]
    UV couplings : [MPhi]
    # ~~~~~~~~~~~~~~~~~~~~~~
    UV couplings value: 0.5
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Loop level of the results : 1Loop
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Expressions for all the WCs in SMEFiT basis
    cpG : [{m: [0.,0]}]
    cpBox : [{m: [-0.009506269972938491,-2]}]
    cp : [{m: [1.e-6,-4]},{m: [3.,2]}]
    # ~~~~~~~~~~~~~~~~~~~~~~
    # Miscellaneous information
    # Matching results address: /x/MatchingResult.dat
    # Export date: Tue 16 Dec 2026 10:00:00
    """)

OLD_INVARS = textwrap.dedent("""\
    import numpy as np
    from utils import inspect_model

    MODEL_SPECS = dict(id="23", collection="TestColl", mass=342, pto="NLO", eft="NHO" )


    def inv1(results):
    \tgX = results.gX
    \treturn np.abs(gX)

    def inv2(results):
    \tgX = results.gX
    \tn = results.n
    \treturn gX*n

    """)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return path


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def load(path):
    return yaml.safe_load(read(path))


def run_cli(*argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = C.main(list(argv))
    return code, out.getvalue(), err.getvalue()


class TempDirTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="m2f_conv_")
        self.summary = write(os.path.join(self.tmp, "data_summary.yaml"), SUMMARY)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)


# ----------------------------------------------------------------------------
# Reading Universal dictionaries
# ----------------------------------------------------------------------------
class TestReadUniversal(TempDirTest):
    def test_uv_dictionary(self):
        card = read_universal(write(os.path.join(self.tmp, "out_UV_dict_Coll_TestColl_Mod_23_Mass_2.5_Tree.yaml"), UV_DICT))
        self.assertEqual((card.kind, card.collection, card.model, card.loop), ("uv", "TestColl", "23", "Tree"))
        self.assertIsInstance(card.model, str)        # YAML would read 23 as an int
        self.assertEqual(card.params, ["gX", "n"])    # YAML would read n as a bool
        self.assertEqual(card.mass_tokens, ["2.5"])
        self.assertEqual(card.mass_string, "2.5")
        self.assertEqual(card.wcs["OpG"], [])          # vanishing WC
        self.assertEqual(card.wcs["OpBox"], [(-0.375, {"gX": 2})])
        self.assertEqual(card.wcs["OpD"], [(0.25, {"gX": 1, "n": 1}), (1.5e-7, {"n": 2})])
        self.assertEqual(card.wcs["Otp"], [(0.00002194921269514923, {})])
        self.assertEqual(card.address, "/x/MatchingResult.dat")
        self.assertEqual(card.notes, [])

    def test_mass_dictionary(self):
        card = read_universal(write(os.path.join(self.tmp, "out_UV_MasScan_dict_Coll_TestColl_Mod_Phi_Mass_1_1Loop.yaml"), MASS_DICT))
        self.assertEqual((card.kind, card.loop, card.params, card.uvcoup), ("mass", "1Loop", ["m"], "0.5"))
        self.assertEqual(card.fixed_couplings, ["lamPhi"])
        self.assertEqual(card.wcs["Op"], [(1e-6, {"m": -4}), (3.0, {"m": 2})])

    def test_several_masses(self):
        for m_line, mstr, py in [("m : [3, 4.5, 2.5] # TeV", "342", ["3", "4.5", "2.5"]),
                                 ("m : {3., 4.5, 2.5} # TeV", "342", ["3.0", "4.5", "2.5"])]:   # older dictionaries
            card = read_universal(write(os.path.join(self.tmp, "d", "x.yaml"), UV_DICT.replace("m : 2.5 # TeV", m_line)))
            self.assertEqual(card.mass_string, mstr)
            self.assertEqual(card.mass_py(V2.yaml_float), py)
            self.assertEqual(min(card.mass_values), 2.5)

    def test_file_name_mismatch_is_a_note(self):
        card = read_universal(write(os.path.join(self.tmp, "out_UV_dict_Coll_TestColl_Mod_23_Mass_7_Tree.yaml"), UV_DICT))
        self.assertTrue(any("mass 7" in n for n in card.notes))

    def test_bad_files(self):
        cases = {
            "unknown loop": UV_DICT.replace("results : Tree", "results : 2Loop"),
            "no couplings": UV_DICT.replace("UV couplings : [gX, n]\n", ""),
            "undeclared coupling": UV_DICT.replace("n: [1,1]", "k: [1,1]"),
            "garbage line": UV_DICT + "hello world\n",
            "bad number": UV_DICT.replace("-0.375", "Complex(1,2)"),
            "non-integer power": UV_DICT.replace("[-0.375,2]", "[-0.375,1.5]"),
            "negative mass": UV_DICT.replace("m : 2.5", "m : -2.5"),
            "repeated WC": UV_DICT + "cpBox : [{gX: [1.,0],n: [1,0]}]\n",
        }
        for what, text in cases.items():
            with self.subTest(what), self.assertRaises(UniversalFormatError):
                read_universal(write(os.path.join(self.tmp, "bad.yaml"), text))

    def test_committed_dictionaries(self):
        files = glob.glob(os.path.join(REPO, "sample_cards", "**", "out_UV*dict_*.yaml"), recursive=True)
        self.assertGreater(len(files), 5)
        for f in files:
            with self.subTest(os.path.basename(f)):
                card = read_universal(f)
                self.assertTrue(any(card.wcs.values()))

    def test_old_reader_of_m2f_v2_still_works(self):
        """compare_eval_v2.py reads dictionaries with yaml.safe_load + model_from_universal_dict."""
        model = V2.model_from_universal_dict(yaml.safe_load(MASS_DICT))
        self.assertEqual((model["kind"], model["params"]), ("mass", ["m"]))
        self.assertEqual(model["wcs"]["OpBox"], [(-0.009506269972938491, {"m": -2})])


# ----------------------------------------------------------------------------
# Old SMEFiT cards
# ----------------------------------------------------------------------------
UV_DICT_NU = UV_DICT.replace("[gX, n]", "[gX, nu]").replace("n: [", "nu: [")


class TestSMEFiTCard(TempDirTest):
    def card(self, text=UV_DICT_NU, name="out_UV_dict_Coll_TestColl_Mod_23_Mass_2.5_Tree.yaml"):
        warnings = []
        c = read_universal(write(os.path.join(self.tmp, name), text))
        datasets, _ = V1.load_data_summary(self.summary)
        txt = V1.card_text_from_universal(c, V1.data_block_from_summary(datasets), warn=warnings.append)
        return c, txt, yaml.safe_load(txt), warnings

    def test_uv_card(self):
        c, txt, y, warnings = self.card()
        self.assertEqual(V1.card_file_name(c), "SMEFiT_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml")
        self.assertTrue(txt.startswith("Model name: 23\nUV Collection: TestColl\nUV model: 23\ncoefficients:\n"))
        co = y["coefficients"]
        self.assertNotIn("OpG", co)                                   # vanishing WC not written
        self.assertEqual(co["OpBox"]["constrain"], [{"gX": [-0.375, 2]}])
        # each term lists only the couplings it contains, the first one with the coefficient
        self.assertEqual(co["OpD"]["constrain"], [{"gX": [0.25, 1], "nu": [1, 1]}, {"nu": [1.5e-7, 2]}])
        self.assertIn("    - nu:\n      - 1.5e-7\n      - 2\n", txt)
        # a constant WC is written with the first coupling at power 0
        self.assertIn("  Otp:\n    constrain:\n    - gX:\n      - 0.00002194921269514923\n      - 0\n", txt)
        # gX has a negative power: prior restricted to positive values, with a warning; nu keeps [-100, 100]
        self.assertIn("  gX:\n    min: 0.001\n    max: 100\n  nu:\n    min: -100\n    max: 100\n", txt)
        self.assertTrue(any("gX" in w and "negative powers" in w for w in warnings))
        self.assertIn("datasets:\n- name: LEP1_EWPOs_2006\n  order: LO\n- name: FCCee_ww_240\n  order: LO\n"
                      "- name: FCCee_zh_240\n  order: NLO_QCD\nexternal_chi2:", txt)
        self.assertTrue(txt.endswith("uv_couplings: true\nrge:\n init_scale: 2500.\n obs_scale: dynamic\n"
                                     " smeft_accuracy: integrate\n yukawa: top\n adm_QCD: False\n"))

    def test_mass_card(self):
        c, txt, y, _ = self.card(MASS_DICT, "out_UV_MasScan_dict_Coll_TestColl_Mod_Phi_Mass_1_1Loop.yaml")
        self.assertEqual(V1.card_file_name(c), "SMEFiT_runcard_MassScan_TestColl_Mod_Phi_UVcoup_0.5_1Loop.yaml")
        self.assertEqual(y["coefficients"]["m"], {"is_mass": True, "min": 0.1, "max": 300})
        self.assertEqual(y["coefficients"]["Op"]["constrain"], [{"m": [1e-6, -4]}, {"m": [3.0, 2]}])
        self.assertIn("      - 1.e-6\n", txt)                       # Mathematica's spelling
        self.assertIn(" init_scale: 4000.0\n", txt)

    def test_data_summary(self):
        datasets, src = V1.load_data_summary(self.summary)
        self.assertEqual([d["name"] for d in datasets], ["LEP1_EWPOs_2006", "FCCee_ww_240", "FCCee_zh_240"])
        self.assertEqual(src, self.summary)
        self.assertEqual(len(V1.OFFLINE_DATASETS), 7)                # match2fit's offline list
        with self.assertRaises(OSError):                               # an explicit source that can't be read is an error
            V1.load_data_summary(os.path.join(self.tmp, "missing.yaml"))

    def test_base_runcard(self):
        good = write(os.path.join(self.tmp, "base.yaml"), "# comment\n\ndata_path: /d\ndatasets: [A, B]\nuse_quad: true\n")
        self.assertEqual(V1.base_text_from_file(good), "data_path: /d\ndatasets: [A, B]\nuse_quad: true\n")
        self.assertEqual(V1.set_use_quad("a: 1\nuse_quad: true\n", False), "a: 1\nuse_quad: false\n")
        self.assertEqual(V1.set_use_quad("a: 1\n", False), "a: 1\nuse_quad: false\n")
        bad = write(os.path.join(self.tmp, "bad.yaml"), "data_path: /d\nrge:\n init_scale: 1\n")
        with self.assertRaises(ValueError):
            V1.base_text_from_file(bad)


# ----------------------------------------------------------------------------
# SMEFiTv2 cards
# ----------------------------------------------------------------------------
class TestSMEFiTv2Card(TempDirTest):
    BASE = "data_path: smefit_database/x\nuse_quad: true\ndatasets:\n  - {name: A, order: LO}\n"

    def test_uv_card(self):
        c = read_universal(write(os.path.join(self.tmp, "x.yaml"), UV_DICT_NU))
        warnings = []
        txt = V2.card_text_from_universal(c, self.BASE, warn=warnings.append, extra_comments=["Converted from x"])
        y = yaml.safe_load(txt)
        self.assertEqual(V2.card_file_name(c), "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml")
        self.assertEqual(y["meta"]["title"], "match2fit UV-coupling scan: 23 (TestColl), M = 2.5 TeV, Tree")
        self.assertIn("# Matching results address: /x/MatchingResult.dat\n# Export date: Tue 16 Dec 2026 10:00:00\n"
                      "# Converted from x\nmeta:\n", txt)
        co = y["coefficients"]
        self.assertNotIn("OpG", co)
        self.assertEqual(co["OpBox"], {"free": False, "vars": ["gX", "nu"], "expr": "-0.375*gX**(2)"})
        self.assertEqual(co["OpD"]["expr"], "0.25*gX**(1)*nu**(1) + 1.5e-7*nu**(2)")
        self.assertEqual(co["Otp"], {"free": False, "value": 0.00002194921269514923})
        self.assertEqual(co["OpW"]["expr"], "2.0 + -1.0*gX**(-2)")          # constant first
        self.assertEqual(co["gX"], {"free": True, "prior": {"dist": "uniform", "low": 0.001, "high": 100.0}, "baseline_value": 1.0})
        self.assertEqual(co["nu"]["prior"]["low"], -100.0)
        self.assertEqual(y["rge"]["init_scale"], 2500.0)
        self.assertEqual(y["actions_"], ["run_ultranest_fit"])
        self.assertTrue(any("negative powers" in w for w in warnings))

    def test_mass_card(self):
        c = read_universal(write(os.path.join(self.tmp, "m.yaml"), MASS_DICT))
        txt = V2.card_text_from_universal(c, self.BASE)
        y = yaml.safe_load(txt)
        self.assertEqual(V2.card_file_name(c), "SMEFiTv2_runcard_MassScan_TestColl_Mod_Phi_UVcoup_0.5_1Loop.yaml")
        self.assertEqual(y["meta"]["title"], "match2fit mass scan: Phi (TestColl), UV couplings = 0.5, 1Loop")
        self.assertEqual(y["coefficients"]["Op"]["expr"], "1.0e-6*m**(-4) + 3.0*m**(2)")
        self.assertEqual(y["coefficients"]["m"]["prior"], {"dist": "uniform", "low": 0.1, "high": 300.0})
        self.assertIn("  init_scale: 1000.0  # GeV; placeholder, mass_scan_table sets it to 1000*m at each point\n", txt)
        self.assertEqual(y["actions_"], ["mass_scan_table"])

    def test_refused_names(self):
        """Names match2fit refuses in a SMEFiTv2 card (smefitV2NameProblems)."""
        for bad in ["n", "yes", "lambda", "exp", "OpBox", "Op"]:
            text = UV_DICT.replace("[gX, n]", f"[gX, {bad}]").replace("n: [", f"{bad}: [")
            c = read_universal(write(os.path.join(self.tmp, "x.yaml"), text))
            with self.subTest(bad), self.assertRaises(ValueError):
                V2.card_text_from_universal(c, self.BASE)

    def test_operator_names_match_match2fit(self):
        with open(os.path.join(REPO, "match2fit.wl"), encoding="utf-8") as f:
            m = re.search(r"\$smefitOperatorNames=\{([^}]*)\}", f.read())
        self.assertIsNotNone(m)
        names = {s.strip().strip('"') for s in m.group(1).split(",")}
        self.assertEqual(len(names), 118)
        self.assertEqual(names, set(V2.SMEFIT_OPERATOR_NAMES))

    def test_invarsfit(self):
        text = UV_DICT.replace("m : 2.5 # TeV", "m : [3, 4.5, 2.5] # TeV")
        c = read_universal(write(os.path.join(self.tmp, "x.yaml"), text))
        new = V2.invarsfit_v2_text(OLD_INVARS, c)
        self.assertEqual(V2.invars_file_name(c), "InvarsFit_TestColl_Model_23_Mass_342_Tree.py")
        self.assertIn('MODEL_SPECS = dict(id="23", collection="TestColl", mass=[3, 4.5, 2.5], loop="Tree")\n'
                      'UV_COUPLINGS = ["gX", "n"]\n\n\ndef inv1(results):\n\tgX = results["gX"]\n\treturn np.abs(gX)\n\n'
                      'def inv2(results):\n\tgX = results["gX"]\n\tn = results["n"]\n\treturn gX*n\n\n\nINVARIANTS = [inv1, inv2]\n', new)
        compile(new, "InvarsFit", "exec")                              # valid Python
        with self.assertRaises(ValueError):
            V2.invarsfit_v2_text("def inv1(results):\n\tprint(1)\n", c)


# ----------------------------------------------------------------------------
# Command line
# ----------------------------------------------------------------------------
class TestCommandLine(TempDirTest):
    def setUp(self):
        super().setUp()
        self.src = os.path.join(self.tmp, "in")
        self.uv = write(os.path.join(self.src, "out_UV_dict_Coll_TestColl_Mod_23_Mass_2.5_Tree.yaml"), UV_DICT_NU)
        self.mass = write(os.path.join(self.src, "sub", "out_UV_MasScan_dict_Coll_TestColl_Mod_Phi_Mass_1_1Loop.yaml"), MASS_DICT)
        write(os.path.join(self.src, "InvarsFit_TestColl_Model_23_Mass_2.5_Tree.py"),
              OLD_INVARS.replace("\tn = results.n\n", "\tnu = results.nu\n").replace("gX*n", "gX*nu"))
        self.out = os.path.join(self.tmp, "out")

    def test_directory_both_formats(self):
        code, out, err = run_cli(self.src, "-o", self.out, "--data-summary", self.summary)
        self.assertEqual(code, 0, err)
        self.assertEqual(sorted(os.listdir(self.out)), [
            "InvarsFit_TestColl_Model_23_Mass_2.5_Tree.py",
            "SMEFiT_runcard_MassScan_TestColl_Mod_Phi_UVcoup_0.5_1Loop.yaml",
            "SMEFiT_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml",
            "SMEFiTv2_runcard_MassScan_TestColl_Mod_Phi_UVcoup_0.5_1Loop.yaml",
            "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml"])
        for f in glob.glob(os.path.join(self.out, "*.yaml")):
            load(f)
        with open(os.path.join(self.out, "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml"), encoding="utf-8") as f:
            self.assertIn("# Converted from out_UV_dict_Coll_TestColl_Mod_23_Mass_2.5_Tree.yaml", f.read())

    def test_no_overwrite_and_dry_run(self):
        self.assertEqual(run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2")[0], 0)
        card = os.path.join(self.out, "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml")
        os.utime(card, (0, 0))
        code, _, err = run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2")
        self.assertEqual(code, 1)
        self.assertIn("exists; use --overwrite", err)
        self.assertEqual(os.path.getmtime(card), 0)                    # untouched
        code, out, _ = run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2", "--overwrite", "--dry-run")
        self.assertEqual(code, 0)
        self.assertIn("would write", out)
        self.assertEqual(os.path.getmtime(card), 0)
        self.assertEqual(run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2", "--overwrite")[0], 0)
        self.assertNotEqual(os.path.getmtime(card), 0)

    def test_next_to_input_keeps_the_invarsfit_file(self):
        before = read(os.path.join(self.src, "InvarsFit_TestColl_Model_23_Mass_2.5_Tree.py"))
        code, _, err = run_cli(self.uv, "-f", "SMEFiTv2")
        self.assertEqual(code, 0, err)
        self.assertIn("InvarsFit file has the name of the one next to the dictionary", err)
        self.assertEqual(read(os.path.join(self.src, "InvarsFit_TestColl_Model_23_Mass_2.5_Tree.py")), before)
        self.assertTrue(os.path.exists(os.path.join(self.src, "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml")))

    def test_options(self):
        sbase = write(os.path.join(self.tmp, "sbase.yaml"), "data_path: /my/data\ndatasets: [A]\nuse_quad: true\n")
        code, _, err = run_cli(self.uv, "-o", self.out, "--smefit-base", sbase, "--eft-order", "NHO",
                               "--action", "chi2_scan_table", "--no-invars")
        self.assertEqual(code, 0, err)
        old = load(os.path.join(self.out, "SMEFiT_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml"))
        new = load(os.path.join(self.out, "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml"))
        self.assertEqual((old["data_path"], old["datasets"], old["use_quad"]), ("/my/data", ["A"], False))
        self.assertEqual((new["use_quad"], new["actions_"]), (False, ["chi2_scan_table"]))
        self.assertFalse(glob.glob(os.path.join(self.out, "InvarsFit_*")))

    def test_errors(self):
        bad_base = write(os.path.join(self.tmp, "b.yaml"), "data_path: x\ncoefficients: {}\n")
        self.assertEqual(run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2", "--base", bad_base)[0], 2)
        self.assertEqual(run_cli(os.path.join(self.tmp, "nope.yaml"))[0], 2)
        # one bad dictionary among good ones: the good ones are written, the exit code says so
        write(os.path.join(self.src, "out_UV_dict_Coll_T_Mod_X_Mass_1_Tree.yaml"), "garbage\n")
        code, _, err = run_cli(self.src, "-o", self.out, "-f", "SMEFiTv2")
        self.assertEqual(code, 1)
        self.assertIn("1 of 3 dictionaries could not be converted", err)
        self.assertEqual(len(glob.glob(os.path.join(self.out, "SMEFiTv2_runcard_*"))), 2)
        # a name a SMEFiTv2 card can't have: no file at all for that model
        write(self.uv, UV_DICT)                                         # coupling n
        shutil.rmtree(self.out)
        code, _, err = run_cli(self.uv, "-o", self.out, "--data-summary", self.summary)
        self.assertEqual(code, 1)
        self.assertIn("read as bool/null by PyYAML", err)
        self.assertFalse(os.path.exists(self.out))

    def test_write_runcards_v2_wrapper(self):
        """The old one-file script writes the same card as convert_runcards.py -f SMEFiTv2."""
        out = os.path.join(self.tmp, "w.yaml")
        run = subprocess.run([sys.executable, os.path.join(UTIL, "write_runcards_v2.py"), self.uv, out],
                             capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(run_cli(self.uv, "-o", self.out, "-f", "SMEFiTv2")[0], 0)
        strip = lambda p: [ln for ln in read(p).splitlines() if not ln.startswith("# Converted from")]  # noqa: E731
        self.assertEqual(strip(out), strip(os.path.join(self.out, "SMEFiTv2_runcard_TestColl_Mod_23_Mass_2.5_Tree.yaml")))

    def test_committed_dictionaries_convert(self):
        code, _, err = run_cli(os.path.join(REPO, "sample_cards"), "-o", self.out, "--data-summary", self.summary)
        self.assertEqual(code, 0, err)
        cards = glob.glob(os.path.join(self.out, "*.yaml"))
        self.assertGreaterEqual(len(cards), 20)
        for f in cards:
            load(f)
        for f in glob.glob(os.path.join(self.out, "InvarsFit_*.py")):
            compile(read(f), f, "exec")


if __name__ == "__main__":
    unittest.main()
