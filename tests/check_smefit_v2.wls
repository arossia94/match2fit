#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  check_smefit_v2.wls

  Checks of the "SMEFiTv2" output format (run cards of the new SMEFiT) and of
  the "OutputFormat" switch. The acceptance tests against a real smefit
  installation are in tests/smefit_v2/ (see the README there).

  Sections
  --------
    1. Formatting helpers: numbers (v2Num), terms of expr, the lines of a WC
       (zero WC not written, constant WC -> value, expr with every coupling in
       vars and the constant first), the lines of a free parameter.
    2. Name check of the UV couplings: identifiers only, no Python keyword, no
       function of the smefit expr namespace, no YAML bool/null word, no SMEFiT
       operator name; a bad name stops the card.
    3. UV scan, Varphi tree (positive powers): layout of the card, base
       runcard, priors [-100, 100] and baseline 0, rge and UltraNest blocks,
       the card gives back the WCs; InvarsFit file for new SMEFiT.
    4. UV scan, CH SILH (negative powers of gSt): prior [0.001, 100], baseline
       1, constant WCs as value, zero WCs absent, the card gives back the WCs.
    5. Toy model with three couplings and negative powers: the multi-coupling
       warning; a model with several couplings and positive powers only
       (multiparticle) has no such warning.
    6. Mass scans: expr in m, prior of m, rge and mass_scan_table blocks, the
       coefficients are the WCs at 1 TeV; more than one mass is an error.
    7. "OutputFormat": an unknown value is an error in the four entry points
       (before the matching is run); "SMEFiTBaseRuncard": a missing base
       runcard and one that defines keys of the card are errors.
    8. Universal dictionaries: several masses are written as a YAML list.

  Usage
  -----
    .claude/bin/wolfram-limited -file tests/check_smefit_v2.wls

  Exits with status 0 if every check passes, 1 otherwise.
*******************************************************************************)

(* ---------------------------------------------------------------- harness -- *)

$repoDir = ParentDirectory[DirectoryName[$InputFileName]];
SetDirectory[$repoDir];

$results = {};
report[section_, label_, pass_, detail_: ""] := (
  AppendTo[$results, {section, label, TrueQ[pass]}];
  Print[If[TrueQ[pass], "  [PASS] ", "  [FAIL] "], label];
  If[detail =!= "" && !TrueQ[pass], Print["          ", detail]];
);
section[title_] := Print["\n=== ", title, " ==="];

(* At most 4 subkernels for the ParallelTable of the package. *)
LaunchKernels[4];
Print["Loading match2fit from ", $repoDir, " ..."];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

(* Private helpers under test. *)
v2Num = match2fit`Private`v2Num;
v2Term = match2fit`Private`smefitV2Term;
v2WCLines = match2fit`Private`smefitV2WCLines;
v2FreeLines = match2fit`Private`smefitV2FreeLines;
v2Names = match2fit`Private`smefitV2NameProblems;
massHandler = match2fit`Private`massHandler;

(* Runs expr and returns {result, list of printed strings}. *)
SetAttributes[withPrints, HoldFirst];
withPrints[expr_] := Module[{r, p},
  {r, p} = Reap[Block[{Print = Sow[StringJoin[ToString /@ {##}]] &}, expr]];
  {r, Flatten[p]}];

Unprotect[NotebookDirectory];
$tmpRoot = CreateDirectory[];
newDir[] := Module[{d = CreateDirectory[FileNameJoin[{$tmpRoot, CreateUUID[]}]]},
  NotebookDirectory[] := d <> $PathnameSeparator; d];

realDiagSMYukas = {
  yu[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  yd[i_, j_] :> (KroneckerDelta[j, 1]*KroneckerDelta[i, 1]*yd[1, 1] + KroneckerDelta[j, 2]*KroneckerDelta[i, 2]*yd[2, 2] + KroneckerDelta[j, 3]*KroneckerDelta[i, 3]*yd[3, 3]),
  yl[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3]),
  yubar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  ydbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yd[1, 1] + KroneckerDelta[j, 2] yd[2, 2] + KroneckerDelta[j, 3] yd[3, 3]),
  ylbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3])};
flaVarphi = Join[realDiagSMYukas, {yVarphiD[i_, j_] :> 0, yVarphiE[i_, j_] :> 0,
   yVarphiU[i_, j_] :> KroneckerDelta[i, 3]*KroneckerDelta[j, 3]*yVarphiuf33, lamvarphi -> lamvarphi}];
flaMulti = {lambdaQ1[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   lambdaQ1bar[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7bar[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   gWtiQ[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*0 + KroneckerDelta[i, 2]*0 + KroneckerDelta[i, 3]*gWqf[3, 3]),
   gWtiLe[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*gWLf[1, 1] + KroneckerDelta[i, 2]*gWLf[2, 2] + KroneckerDelta[i, 3]*gWLf[3, 3])};

$varphi = FileNameJoin[{$repoDir, "sample_results", "MatchingResult_Varphi_oneloop.dat"}];
$multi = FileNameJoin[{$repoDir, "sample_results", "MatchingResult_multiparticle_treelevel.dat"}];
$silh = FileNameJoin[{$repoDir, "sample_results", "MatchingOutput_CompositeScenario_SILH.dat"}];
$baseFile = FileNameJoin[{$repoDir, "utilities", "base_runcard_FCCee_v2.yaml"}];

(* A number as written in a SMEFiTv2 card: digits, a dot and at least one
   digit after it, an optional signed exponent (YAML 1.1 and 1.2 float). *)
v2NumberQ[s_String] := StringMatchQ[s, RegularExpression["-?[0-9]+\\.[0-9]+(e[-+][0-9]+)?"]];
(* The term grammar of expr (validate_v2_card.py). *)
exprGrammarQ[s_String] := StringMatchQ[s, RegularExpression[
   "-?[0-9]+(\\.[0-9]*)?([eE][-+][0-9]+)?(\\*[A-Za-z_][A-Za-z0-9_]*\\*\\*\\(-?[0-9]+\\))*( \\+ -?[0-9]+(\\.[0-9]*)?([eE][-+][0-9]+)?(\\*[A-Za-z_][A-Za-z0-9_]*\\*\\*\\(-?[0-9]+\\))*)*"]];

(* Reads the coefficients block of a SMEFiTv2 card:
   <|name -> <|"free" -> "false", "vars" -> "[..]", "expr" -> "...", ...|>, ...|>
   (values are the strings after "key: ", expr without its quotes). *)
readV2Coeffs[file_] := Module[{lines, i, res = <||>, cur = None},
  lines = StringSplit[Import[file, "Text"], "\n"];
  i = First@FirstPosition[lines, "coefficients:"];
  Do[
    Which[
      StringMatchQ[l, "  " ~~ Except[" "] ~~ ___ ~~ ":"], cur = StringTake[StringTrim[l], {1, -2}]; res[cur] = <||>,
      StringStartsQ[l, "    "] && cur =!= None,
        Module[{kv = StringSplit[StringTrim[l], ": ", 2]},
          res[cur] = Append[res[cur], kv[[1]] -> StringTrim[kv[[2]], "\""]]],
      True, Break[]],
    {l, lines[[i + 1 ;;]]}];
  res];
(* Value of an expr string at the parameter rules (parameter name strings -> numbers). *)
exprValue[expr_String, rules_] := ToExpression[StringReplace[expr, {"**" -> "^",
     RegularExpression["([0-9])e\\+?(-?[0-9]+)"] -> "$1*^$2"}]] /. (ToExpression[#[[1]]] -> #[[2]] & /@ rules);
(* Value of a WC entry of the card. *)
entryValue[entry_, rules_] := Which[KeyExistsQ[entry, "value"], exprValue[entry["value"], {}],
   KeyExistsQ[entry, "expr"], exprValue[entry["expr"], rules], True, Missing[]];
(* The dictionary the cards are printed from, at a given mass, as <|"O..." -> expression|>. *)
dictAt[file_, mass_, loop_, fla_] := Module[{d, s, rep},
  {d, s, rep} = massHandler[file, mass, loop, fla];
  Association[("O" <> StringDrop[printNameWCs[#[[1]]], 1]) -> #[[2]] & /@ Chop[d /. rep]]];
(* Largest relative difference between the dictionary and the card over the points
   (lists of rules name string -> number); WCs absent from the card must vanish. *)
worstDiff[dict_, coeffs_, points_] := Max[Flatten[Table[
     Module[{w = N[dict[op] /. (ToExpression[#[[1]]] -> #[[2]] & /@ pt)],
             c = If[KeyExistsQ[coeffs, op], entryValue[coeffs[op], pt], 0]},
       If[Abs[w - c] <= 10^-15, 0, Abs[w - c]/Max[10^-300, Abs[w], Abs[c]]]],
     {op, Keys[dict]}, {pt, points}]]];
(* Text of the base runcard below its leading comments. *)
baseBody[file_] := Module[{l = StringSplit[Import[file, "Text"], "\n", All]},
  StringRiffle[Drop[l, LengthWhile[l, StringStartsQ[#, "#"] || StringTrim[#] === "" &]], "\n"]];

(* ============================================================== SECTION 1 == *)

section["1. Formatting helpers"];

report[1, "v2Num: machine reals with a digit after the dot and a signed exponent",
  {v2Num[100.], v2Num[0.25], v2Num[-0.5], v2Num[1.5*^7], v2Num[1.*^-6], v2Num[1.*^20], v2Num[10000.]} ===
    {"100.0", "0.25", "-0.5", "1.5e+7", "1.0e-6", "1.0e+20", "10000.0"},
  ToString[{v2Num[100.], v2Num[0.25], v2Num[-0.5], v2Num[1.5*^7], v2Num[1.*^-6], v2Num[1.*^20], v2Num[10000.]}]];
report[1, "v2Num: integers, rationals and arbitrary-precision numbers become machine reals (no backtick)",
  {v2Num[0], v2Num[3], v2Num[1/4], v2Num[N[1/3, 30]]} === {"0.0", "3.0", "0.25", "0.3333333333333333"},
  ToString[{v2Num[0], v2Num[3], v2Num[1/4], v2Num[N[1/3, 30]]}]];
report[1, "v2Num: every output reads back as the same number",
  AllTrue[{0.0034869466902073772, -0.000701990043430511, 8.11855854642791*^-6, 123456.789, 1.*^-30},
    ToExpression[StringReplace[v2Num[#], "e" -> "*^"]] == # &]];
report[1, "term: coefficient then *name**(p) for each non-zero power, in the order of the names",
  v2Term[{0.5, {2, 0, -1}}, {"gA", "gB", "gC"}, 1] === "0.5*gA**(2)*gC**(-1)" &&
  v2Term[{-0.25, {0, 0, 0}}, {"gA", "gB", "gC"}, 1] === "-0.25"];
report[1, "term of a mass scan: the power of m is minus the power of 1/m",
  v2Term[{0.01, {2}}, {"m"}, -1] === "0.01*m**(-2)"];
report[1, "a vanishing WC gives no line", v2WCLines["OpD", {}, {"g"}, 1] === {}];
report[1, "a WC without powers of the couplings is a fixed value",
  v2WCLines["OpG", {{0.5, {0, 0}}}, {"g1", "g2"}, 1] === {"  OpG:", "    free: false", "    value: 0.5"}];
report[1, "an expr lists every coupling in vars and starts with the constant term",
  v2WCLines["OpBox", {{-0.7, {-2, 0}}, {0.3, {0, 0}}, {-0.5, {2, 0}}}, {"g1", "g2"}, 1] ===
    {"  OpBox:", "    free: false", "    vars: [g1, g2]", "    expr: \"0.3 + -0.7*g1**(-2) + -0.5*g1**(2)\""},
  ToString[v2WCLines["OpBox", {{-0.7, {-2, 0}}, {0.3, {0, 0}}, {-0.5, {2, 0}}}, {"g1", "g2"}, 1]]];
report[1, "a free parameter: uniform prior and baseline_value",
  v2FreeLines["gSt", {0.001, 100}, 1.] === {"  gSt:", "    free: true", "    prior: {dist: uniform, low: 0.001, high: 100.0}", "    baseline_value: 1.0"}];

(* ============================================================== SECTION 2 == *)

section["2. Name check of the UV couplings"];

report[2, "plain identifiers pass", AllTrue[{"gSt", "lamvarphi", "yVarphiuf33", "_g", "g_1", "Yes2", "m"}, v2Names[#, {}] === {} &]];
Do[With[{n = pair[[1]], why = pair[[2]]}, report[2, "'" <> n <> "' is rejected (" <> why <> ")", v2Names[n, {"OpBox"}] =!= {}]],
  {pair, {{"1g", "not an identifier"}, {"g.x", "not an identifier"}, {"g(1,1)", "CForm of an indexed coupling"},
          {"lambda", "Python keyword"}, {"None", "Python keyword"}, {"match", "soft keyword"},
          {"abs", "smefit expr function"}, {"pi", "smefit expr function"}, {"sqrt", "smefit expr function"},
          {"yes", "YAML bool"}, {"Off", "YAML bool, any case"}, {"null", "YAML null"}, {"TRUE", "YAML bool"},
          {"OpD", "SMEFiT operator"}, {"Otp", "SMEFiT operator"}, {"OpBox", "WC of the card"}}}];
report[2, "a non-string name is rejected", v2Names[g[1, 1], {}] =!= {}];

Do[
  Module[{dir, r, p, fla},
    fla = Join[realDiagSMYukas, {yVarphiD[i_, j_] :> 0, yVarphiE[i_, j_] :> 0,
       yVarphiU[i_, j_] :> KroneckerDelta[i, 3]*KroneckerDelta[j, 3]*yVarphiuf33, lamvarphi -> ToExpression[bad]}];
    dir = newDir[];
    {r, p} = withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> fla, "Collection" -> "T",
        "Model" -> "Varphi", "OutputFormat" -> "SMEFiTv2", "UVinvariants" -> "False"]];
    report[2, "a coupling renamed '" <> bad <> "' stops the card: $Failed, an error, no file",
      r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] && StringContainsQ[#, bad] &],
      ToString[{r, FileNames["*", dir], p}]]],
  {bad, {"lambda", "yes", "OpD"}}];

(* ============================================================== SECTION 3 == *)

section["3. UV scan, Varphi tree"];

Module[{dir, r, p, files, card, text, lines, coeffs, wcs, dict, pts, inv, invText, base},
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> "SMEFiTv2"]];
  files = FileNameTake /@ FileNames["*", dir];
  report[3, "a SMEFiTv2 card and an InvarsFit file, with the expected names",
    Sort[files] === {"InvarsFit_1LoopMatching_Model_Varphi_Mass_10_Tree.py", "SMEFiTv2_runcard_1LoopMatching_Mod_Varphi_Mass_10_Tree.yaml"},
    ToString[files]];
  report[3, "no error, no warning", !AnyTrue[p, StringContainsQ[#, "ERROR" | "WARNING"] &], ToString[p]];
  card = FileNameJoin[{dir, "SMEFiTv2_runcard_1LoopMatching_Mod_Varphi_Mass_10_Tree.yaml"}];
  text = ReadString[card]; lines = StringSplit[text, "\n", All];
  report[3, "header: comments, then meta with a quoted title and quoted keywords",
    StringStartsQ[text, "# match2fit card for new SMEFiT (OutputFormat -> \"SMEFiTv2\")\n# Model name: Varphi\n# UV Collection: 1LoopMatching\n# UV model: Varphi\n"] &&
    MemberQ[lines, "meta:"] &&
    MemberQ[lines, "  title: \"match2fit UV-coupling scan: Varphi (1LoopMatching), M = 10 TeV, Tree\""] &&
    MemberQ[lines, "  keywords: [\"match2fit\", \"uv_scan\", \"1LoopMatching\", \"Varphi\", \"Tree\"]"]];
  report[3, "no old-SMEFiT top-level key", NoneTrue[lines, StringMatchQ[#, RegularExpression[
       "(Model name|UV Collection|UV model|uv_couplings|result_path|nlive|maxiter|frac_remain|lepsilon|target_evidence_unc|target_post_unc)\\s*:.*"]] &]];
  report[3, "the base runcard is copied verbatim, without its comments",
    StringContainsQ[text, "\n\n" <> baseBody[$baseFile] <> "\n\ncoefficients:\n"]];
  report[3, "no Mathematica artefacts (*^, backtick, Complex, tab)", !StringContainsQ[text, "*^" | "`" | "Complex" | "\t"]];
  coeffs = readV2Coeffs[card];
  report[3, "coefficients: the WCs, then lamvarphi and yVarphiuf33",
    Keys[coeffs] === {"OQt1", "OQt8", "Otp", "Op", "lamvarphi", "yVarphiuf33"}, ToString[Keys[coeffs]]];
  wcs = Select[coeffs, #["free"] === "false" &];
  report[3, "every WC: free false, vars = both couplings, expr follows the term grammar",
    AllTrue[Values[wcs], #["vars"] === "[lamvarphi, yVarphiuf33]" && exprGrammarQ[#["expr"]] &]];
  report[3, "Otp = -0.01*lamvarphi**(1)*yVarphiuf33**(1)", wcs["Otp"]["expr"] === "-0.01*lamvarphi**(1)*yVarphiuf33**(1)"];
  report[3, "couplings: uniform prior [-100.0, 100.0], baseline_value 0.0",
    AllTrue[{"lamvarphi", "yVarphiuf33"}, coeffs[#]["prior"] === "{dist: uniform, low: -100.0, high: 100.0}" &&
      coeffs[#]["baseline_value"] === "0.0" && coeffs[#]["free"] === "true" &]];
  report[3, "rge block: init_scale 10000.0 (1000 x mass in TeV), dynamic obs_scale",
    SequenceCount[lines, {"rge:", "  init_scale: 10000.0  # GeV = 1000 x lightest UV mass (TeV)", "  obs_scale: dynamic",
      "  smeft_accuracy: integrate", "  yukawa: top", "  adm_QCD: false"}] == 1];
  report[3, "run block: ultranest_settings and actions_ run_ultranest_fit, at the end",
    StringEndsQ[text, "ultranest_settings:\n  Run_settings:\n    min_num_live_points: 1000\n    dlogz: 0.5\n    dKL: 0.5\n    frac_remain: 0.001\n    Lepsilon: 0.001\n    max_num_improvement_loops: 0\nactions_:\n  - run_ultranest_fit\n"]];
  dict = dictAt[$varphi, 10, 0, flaVarphi];
  pts = {{"lamvarphi" -> 0.7, "yVarphiuf33" -> -1.3}, {"lamvarphi" -> -4.2, "yVarphiuf33" -> 2.9}};
  report[3, "the card gives back every WC of the dictionary (2 points)", worstDiff[dict, wcs, pts] < 10^-12,
    "worst relative difference: " <> ToString[worstDiff[dict, wcs, pts]]];
  (* InvarsFit for new SMEFiT. *)
  invText = Import[FileNameJoin[{dir, "InvarsFit_1LoopMatching_Model_Varphi_Mass_10_Tree.py"}], "Text"];
  report[3, "InvarsFit: no 'from utils import inspect_model', couplings read as results[\"name\"]",
    !StringContainsQ[invText, "inspect_model"] && StringContainsQ[invText, "lamvarphi = results[\"lamvarphi\"]"] &&
      !StringContainsQ[invText, RegularExpression["(?<![\\w])results\\.[A-Za-z_]"]]];
  report[3, "InvarsFit: MODEL_SPECS, UV_COUPLINGS, INVARIANTS and a __main__ block",
    StringContainsQ[invText, "MODEL_SPECS = dict(id=\"Varphi\", collection=\"1LoopMatching\", mass=10, loop=\"Tree\")"] &&
    StringContainsQ[invText, "UV_COUPLINGS = [\"lamvarphi\", \"yVarphiuf33\"]"] &&
    StringContainsQ[invText, "INVARIANTS = [inv1, inv2]"] && StringContainsQ[invText, "if __name__ == \"__main__\":"] &&
    StringContainsQ[invText, "inv_posterior.json"]];
  (* The other formats keep the old InvarsFit file. *)
  dir = newDir[];
  withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> "SMEFiT"]];
  report[3, "\"SMEFiT\": the old InvarsFit file (inspect_model, results.name)",
    Module[{t = Import[FileNameJoin[{dir, "InvarsFit_1LoopMatching_Model_Varphi_Mass_10_Tree.py"}], "Text"]},
      StringContainsQ[t, "from utils import inspect_model"] && StringContainsQ[t, "results.lamvarphi"]]];
];

(* ============================================================== SECTION 4 == *)

section["4. UV scan, CH SILH (negative powers)"];

Module[{dir, r, p, card, coeffs, wcs, dict, nonzero, pts},
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$silh, 10, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "FutureColliders", "Model" -> "CompositeHiggsSILH", "OutputFormat" -> "SMEFiTv2", "UVinvariants" -> "False"]];
  card = FileNameJoin[{dir, "SMEFiTv2_runcard_FutureColliders_Mod_CompositeHiggsSILH_Mass_10_Tree.yaml"}];
  report[4, "one SMEFiTv2 card, no InvarsFit file", FileNames["*", dir] === {card}, ToString[FileNames["*", dir]]];
  report[4, "the prior warning names gSt; no multi-coupling warning (one coupling)",
    AnyTrue[p, StringContainsQ[#, "WARNING"] && StringContainsQ[#, "gSt"] && StringContainsQ[#, "[0.001, 100]"] &] &&
    !AnyTrue[p, StringContainsQ[#, "chi2_scan_table"] &]];
  coeffs = readV2Coeffs[card];
  wcs = Select[coeffs, #["free"] === "false" &];
  report[4, "gSt: prior [0.001, 100.0], baseline_value 1.0",
    coeffs["gSt"]["prior"] === "{dist: uniform, low: 0.001, high: 100.0}" && coeffs["gSt"]["baseline_value"] === "1.0"];
  report[4, "negative powers are written as gSt**(-2)", AnyTrue[Values[wcs], StringContainsQ[Lookup[#, "expr", ""], "*gSt**(-2)"] &]];
  report[4, "WCs without gSt are fixed values (OpG, OWWW)",
    KeyExistsQ[wcs["OpG"], "value"] && !KeyExistsQ[wcs["OpG"], "vars"] && v2NumberQ[wcs["OpG"]["value"]] && KeyExistsQ[wcs["OWWW"], "value"]];
  report[4, "OpBox: constant first, then the 1/gSt^2 and gSt^2 terms",
    StringMatchQ[wcs["OpBox"]["expr"], RegularExpression["-?[0-9.e+-]+ \\+ -?[0-9.e+-]+\\*gSt\\*\\*\\(-2\\) \\+ -?[0-9.e+-]+\\*gSt\\*\\*\\(2\\)"]],
    wcs["OpBox"]["expr"]];
  report[4, "every expr follows the term grammar and every value is a number",
    AllTrue[Values[wcs], If[KeyExistsQ[#, "expr"], exprGrammarQ[#["expr"]] && #["vars"] === "[gSt]", v2NumberQ[#["value"]]] &]];
  dict = dictAt[$silh, 10, 0, realDiagSMYukas];
  nonzero = Select[Keys[dict], dict[#] =!= 0 && dict[#] =!= 0. &];
  report[4, "zero WCs are not written: the card has exactly the non-zero WCs",
    Sort[Keys[wcs]] === Sort[nonzero], ToString[{Complement[Keys[wcs], nonzero], Complement[nonzero, Keys[wcs]]}]];
  pts = {{"gSt" -> 0.37}, {"gSt" -> 1.3}, {"gSt" -> 4.1}};
  report[4, "the card gives back every WC of the dictionary (3 values of gSt)", worstDiff[dict, wcs, pts] < 10^-12,
    "worst relative difference: " <> ToString[worstDiff[dict, wcs, pts]]];
];

(* ============================================================== SECTION 5 == *)

section["5. Several couplings: the warning about single-coupling scans"];

(* Toy model from the SILH input (as in check_negative_powers.wls): gSt -> gA and
   three WCs rewritten with gA, gB, gC and negative powers. *)
Module[{data, toy, dir, r, p, card, coeffs, wcs, dict, pts, gA, gB, gC, mSt},
  {gA, gB, gC, mSt} = ToExpression[{"gA", "gB", "gC", "mSt"}];
  data = Get[$silh];
  data[[3]] = data[[3]] /. ToExpression["gSt"] -> gA;
  data[[3]] = data[[3]] /. {
     (ToExpression["alphaOHW"] -> _) -> (ToExpression["alphaOHW"] -> (gB^2/gA^2 + gC^2 - gB gC)/mSt^2),
     (ToExpression["alphaOHG"] -> _) -> (ToExpression["alphaOHG"] -> (gC^3/(gA gB) + 1/10)/mSt^2),
     (ToExpression["alphaOHB"] -> _) -> (ToExpression["alphaOHB"] -> (gA^2 gB^-2 gC^-1)/mSt^2)};
  toy = FileNameJoin[{$tmpRoot, "toy3.dat"}];
  Put[data, toy];
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[toy, 10, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "T", "Model" -> "Toy", "OutputFormat" -> "SMEFiTv2", "UVinvariants" -> "False"]];
  card = FileNameJoin[{dir, "SMEFiTv2_runcard_T_Mod_Toy_Mass_10_Tree.yaml"}];
  report[5, "toy (3 couplings, negative powers): the card is printed", FileExistsQ[card] && !AnyTrue[p, StringContainsQ[#, "ERROR"] &]];
  report[5, "toy: warning that chi2_scan_table / plot_chi2_scan / individual fits are singular",
    AnyTrue[p, StringContainsQ[#, "WARNING"] && StringContainsQ[#, "chi2_scan_table"] && StringContainsQ[#, "run_individual_*_fits"] &],
    ToString[p]];
  coeffs = readV2Coeffs[card];
  wcs = Select[coeffs, #["free"] === "false" &];
  report[5, "toy: gA, gB, gC have prior [0.001, 100.0] and baseline_value 1.0",
    AllTrue[{"gA", "gB", "gC"}, coeffs[#]["prior"] === "{dist: uniform, low: 0.001, high: 100.0}" && coeffs[#]["baseline_value"] === "1.0" &]];
  report[5, "toy: every expr lists all the couplings in vars, also when it uses only some of them",
    AllTrue[Select[Values[wcs], KeyExistsQ[#, "expr"] &], #["vars"] === "[gA, gB, gC]" &] &&
    StringContainsQ[wcs["OpBox"]["expr"], "gA"] && !StringContainsQ[wcs["OpBox"]["expr"], "gB" | "gC"]];
  dict = dictAt[toy, 10, 0, realDiagSMYukas];
  pts = {{"gA" -> 0.3, "gB" -> 1.7, "gC" -> -2.2}, {"gA" -> 2.5, "gB" -> -0.4, "gC" -> 0.9}};
  report[5, "toy: the card gives back every WC of the dictionary (2 points)", worstDiff[dict, wcs, pts] < 10^-12,
    "worst relative difference: " <> ToString[worstDiff[dict, wcs, pts]]];

  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$multi, 1, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W", "OutputFormat" -> "SMEFiTv2"]];
  report[5, "multiparticle (7 couplings, positive powers only): card printed, no warning",
    Length[FileNames["SMEFiTv2_runcard_*", dir]] == 1 && !AnyTrue[p, StringContainsQ[#, "WARNING" | "ERROR"] &], ToString[p]];
  coeffs = readV2Coeffs[First@FileNames["SMEFiTv2_runcard_*", dir]];
  report[5, "multiparticle: all couplings with baseline_value 0.0 and prior [-100.0, 100.0]",
    Module[{fr = Select[coeffs, #["free"] === "true" &]},
      Length[fr] == 7 && AllTrue[Values[fr], #["baseline_value"] === "0.0" && #["prior"] === "{dist: uniform, low: -100.0, high: 100.0}" &]]];

  (* Several masses. *)
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$multi, {3., 4.5, 2.5}, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W_NoDegen", "OutputFormat" -> "SMEFiTv2"]];
  Module[{t = ReadString[FileNameJoin[{dir, "SMEFiTv2_runcard_MultiParticleCollection_Mod_Q1_Q7_W_NoDegen_Mass_342_Tree.yaml"}]],
          inv = ReadString[FileNameJoin[{dir, "InvarsFit_MultiParticleCollection_Model_Q1_Q7_W_NoDegen_Mass_342_Tree.py"}]]},
    report[5, "three masses: the title lists them and init_scale is 1000 x the lightest one",
      StringQ[t] && StringContainsQ[t, "  title: \"match2fit UV-coupling scan: Q1_Q7_W_NoDegen (MultiParticleCollection), M = 3.0, 4.5, 2.5 TeV, Tree\"\n"] &&
      StringContainsQ[t, "\n  init_scale: 2500.0  # GeV"]];
    report[5, "three masses: MODEL_SPECS of the InvarsFit file has the list of masses",
      StringQ[inv] && StringContainsQ[inv, "mass=[3.0, 4.5, 2.5], loop=\"Tree\")"]]];
];

(* ============================================================== SECTION 6 == *)

section["6. Mass scans"];

Module[{dir, r, p, card, text, lines, coeffs, wcs, dict, gSt, fake, files},
  gSt = ToExpression["gSt"];
  dir = newDir[];
  {r, p} = withPrints[matchResToMasScanCard[$silh, 2, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiTv2"]];
  card = FileNameJoin[{dir, "SMEFiTv2_runcard_MassScan_T_Mod_SILH_UVcoup_2_Tree.yaml"}];
  report[6, "CH SILH mass scan at gSt = 2: one SMEFiTv2 card, no error", FileNames["*", dir] === {card} && !AnyTrue[p, StringContainsQ[#, "ERROR"] &],
    ToString[{FileNames["*", dir], p}]];
  text = ReadString[card]; lines = StringSplit[text, "\n", All];
  report[6, "title with the UV couplings, keyword mass_scan",
    MemberQ[lines, "  title: \"match2fit mass scan: SILH (T), UV couplings = 2, Tree\""] &&
    MemberQ[lines, "  keywords: [\"match2fit\", \"mass_scan\", \"T\", \"SILH\", \"Tree\"]"]];
  coeffs = readV2Coeffs[card];
  wcs = Select[coeffs, #["free"] === "false" &];
  report[6, "only one free parameter, m: prior [0.1, 300.0] TeV, baseline_value 1.0",
    Keys[Select[coeffs, #["free"] === "true" &]] === {"m"} &&
    coeffs["m"]["prior"] === "{dist: uniform, low: 0.1, high: 300.0}" && coeffs["m"]["baseline_value"] === "1.0"];
  report[6, "every WC is an expr of m with negative powers (vars [m])",
    AllTrue[Values[wcs], #["vars"] === "[m]" && exprGrammarQ[#["expr"]] && StringContainsQ[#["expr"], "*m**(-"] &]];
  report[6, "rge block with the placeholder init_scale; chi2_scan_settings and mass_scan_table at the end",
    MemberQ[lines, "rge:"] && AnyTrue[lines, StringStartsQ[#, "  init_scale: 1000.0  # GeV"] &] &&
    StringEndsQ[text, "chi2_scan_settings:\n  n_points: 50\nactions_:\n  - mass_scan_table\n"]];
  dict = dictAt[$silh, 1, 0, realDiagSMYukas] /. gSt -> 2;
  report[6, "at m = 1 TeV the card gives the WCs at gSt = 2, 1/gSt^2 terms included",
    worstDiff[dict, wcs, {{"m" -> 1.}}] < 10^-12, "worst relative difference: " <> ToString[worstDiff[dict, wcs, {{"m" -> 1.}}]]];
  report[6, "at m = 3 TeV the card scales as 1/m^2 (and 1/m^4)",
    worstDiff[dictAt[$silh, 3, 0, realDiagSMYukas] /. gSt -> 2, wcs, {{"m" -> 3.}}] < 10^-12];

  (* More than one mass: mass_scan_table scans one free coefficient. massHandler
     always gives one mass for mass scans of these inputs, so a second mass is added. *)
  fake = Module[{h = massHandler[$silh, 1, 0, realDiagSMYukas]}, {h[[1]], h[[2]], Prepend[h[[3]], ToExpression["mX"] -> 1]}];
  dir = newDir[];
  {r, p} = withPrints[Block[{match2fit`Private`massHandler = Function[{f, ms, l, fl}, fake]},
      matchResToMasScanCard[$silh, 2, 0, "UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiTv2"]]];
  report[6, "two masses: $Failed, an error about mass_scan_table, no file",
    r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] && StringContainsQ[#, "exactly one UV mass"] &],
    ToString[{r, p}]];
  dir = newDir[];
  {r, p} = withPrints[Block[{match2fit`Private`massHandler = Function[{f, ms, l, fl}, fake]},
      matchResToMasScanCard[$silh, 2, 0, "UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiT"]]];
  report[6, "two masses are still allowed in the old SMEFiT format", Length[FileNames["SMEFiT_runcard_*", dir]] == 1];
  dir = newDir[];
  {r, p} = withPrints[matchResToMasScanCard[$silh, 0, 0, "UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiTv2"]];
  report[6, "gSt = 0 with negative powers: $Failed and no card, as in the other formats",
    r === $Failed && FileNames["*", dir] === {}];
];

(* ============================================================== SECTION 7 == *)

section["7. OutputFormat and SMEFiTBaseRuncard"];

Module[{dir, r, p, called, base},
  Do[
    dir = newDir[];
    {r, p} = withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi", "OutputFormat" -> fmt]];
    report[7, "matchResToUVscanCard, OutputFormat " <> ToString[InputForm[fmt]] <> ": $Failed, an error, no file",
      r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] && StringContainsQ[#, "SMEFiTv2"] &], ToString[p]];
    dir = newDir[];
    {r, p} = withPrints[matchResToMasScanCard[$varphi, 1, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi", "OutputFormat" -> fmt]];
    report[7, "matchResToMasScanCard, OutputFormat " <> ToString[InputForm[fmt]] <> ": $Failed, an error, no file",
      r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] &]],
    {fmt, {"SMEFIT", "smefitv2", "Universal "}}];
  (* modelTo*: the format is checked before MatchmakerEFT is run. *)
  Do[
    called = False;
    {r, p} = withPrints[Block[{match2fit`Private`matcherMMEFT = (called = True; Null) &},
        f[$tmpRoot, "NoModel", 1, 0, "OutputFormat" -> "SMEFiT2"]]];
    report[7, ToString[f] <> ", unknown OutputFormat: error before the matching is run",
      r === $Failed && !called && AnyTrue[p, StringContainsQ[#, "ERROR"] &]],
    {f, {modelToUVscanCard, modelToMasScanCard}}];

  (* A missing base runcard. *)
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi",
      "OutputFormat" -> "SMEFiTv2", "SMEFiTBaseRuncard" -> FileNameJoin[{$tmpRoot, "missing.yaml"}]]];
  report[7, "SMEFiTv2 with a missing base runcard: $Failed, an error, no file",
    r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] && StringContainsQ[#, "SMEFiTBaseRuncard"] &]];
  (* A base runcard that defines a key the card writes. *)
  base = FileNameJoin[{$tmpRoot, "bad_base.yaml"}];
  Export[base, "# a comment\ndata_path: x\nrge:\n  init_scale: 1.\n", "Text"];
  dir = newDir[];
  {r, p} = withPrints[matchResToMasScanCard[$varphi, 1, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi",
      "OutputFormat" -> "SMEFiTv2", "SMEFiTBaseRuncard" -> base]];
  report[7, "SMEFiTv2 with a base runcard that has an rge key: $Failed, an error naming rge, no file",
    r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] && StringContainsQ[#, "rge"] &]];
  (* A user base runcard. *)
  base = FileNameJoin[{$tmpRoot, "my_base.yaml"}];
  Export[base, "# my base\n\ndata_path: /data\ntheory_path: /theory\nuse_quad: false\ndatasets:\n  - {name: LEP1_EWPOs_2006, order: LO}\n\n", "Text"];
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi",
      "OutputFormat" -> "SMEFiTv2", "UVinvariants" -> "False", "SMEFiTBaseRuncard" -> base]];
  report[7, "a user base runcard is copied verbatim instead of the default",
    Module[{t = Import[First@FileNames["SMEFiTv2_runcard_*", dir], "Text"]},
      StringContainsQ[t, "\n\ndata_path: /data\ntheory_path: /theory\nuse_quad: false\ndatasets:\n  - {name: LEP1_EWPOs_2006, order: LO}\n\ncoefficients:\n"] &&
      !StringContainsQ[t, "# my base"] && !StringContainsQ[t, "commondata_projections_L0"]]];
];

(* ============================================================== SECTION 8 == *)

section["8. Universal dictionaries"];

Module[{dir, r, p, lines},
  dir = newDir[];
  withPrints[matchResToUVscanCard[$multi, {3., 4.5, 2.5}, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W_NoDegen", "UVinvariants" -> "False"]];
  lines = StringSplit[Import[First@FileNames["out_UV_dict_*", dir], "Text"], "\n"];
  report[8, "several masses: m : [3., 4.5, 2.5] (a YAML list, not a mapping)", MemberQ[lines, "m : [3., 4.5, 2.5] # TeV"],
    ToString[Select[lines, StringStartsQ[#, "m :"] &]]];
  dir = newDir[];
  withPrints[matchResToUVscanCard[$varphi, 10, 0, "UVFlavourAssumption" -> flaVarphi, "Collection" -> "T", "Model" -> "Varphi", "UVinvariants" -> "False"]];
  lines = StringSplit[Import[First@FileNames["out_UV_dict_*", dir], "Text"], "\n"];
  report[8, "one mass: m : 10 as before", MemberQ[lines, "m : 10 # TeV"]];
];

DeleteDirectory[$tmpRoot, DeleteContents -> True];

(* ---------------------------------------------------------------- summary -- *)

Module[{nPass, nFail},
  nPass = Count[$results, {_, _, True}];
  nFail = Length[$results] - nPass;
  Print["\n================================================================"];
  Print["  ", nPass, " passed, ", nFail, " failed, ", Length[$results], " total"];
  If[nFail > 0,
    Print["\n  Failures:"];
    Do[Print["    (section ", r[[1]], ") ", r[[2]]], {r, Select[$results, !#[[3]] &]}];
  ];
  Print["================================================================"];
  CloseKernels[];
  Exit[If[nFail > 0, 1, 0]];
];
