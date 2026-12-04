#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  check_negative_powers.wls

  Checks of the support for WCs with negative powers of the UV couplings, as in
  the composite Higgs (CH) models (1/gSt^2 terms), ported from the
  negative-powers-handling branch (PR #7).

  Sections
  --------
    1. Decomposition helpers: laurentCoefficientList, wcDecomposition,
       funcTermPol, numToYAML. Polynomials must decompose exactly as
       CoefficientList did before the port, so the cards of the other models
       are unchanged.
         A. unexpanded input keeps all its terms
         B. an expression that is not a Laurent polynomial is an error
         C. the decomposition must give the expression back
         D. complex coefficients: noise is dropped, a real imaginary part is an error
         E. a WC that vanishes is skipped, whatever the number of couplings
    2. CH SILH cards, UV scan, SMEFiT and Universal formats: every coefficient
       is a number, and the terms of each card give back the WCs of the
       dictionary (F). The UV invariants are skipped with a note.
    3. A toy model with three couplings and mixed negative powers, built from
       the SILH input: each term lists only the couplings that appear in it,
       constant terms carry the first coupling at power 0 (G), and the card
       gives back the dictionary.
    4. Mass-scan cards of the CH SILH model: the coefficients of the powers of
       1/M equal the WCs evaluated at the fixed coupling, and a coupling with
       negative powers can't be fixed to 0 (H).
    5. Prior ranges: a coupling with negative powers gets [0.001, 100] and a
       warning (which mentions odd powers when there are some); a model with
       positive powers only keeps [-100, 100] and no warning.
    6. The committed CH cards are what the package prints now.

  Usage
  -----
    wolframscript -file tests/check_negative_powers.wls

  Exits with status 0 if every check passes, 1 otherwise.
*******************************************************************************)

(* ---------------------------------------------------------------- harness -- *)

$repoDir = ParentDirectory[DirectoryName[$InputFileName]];
SetDirectory[$repoDir];

$results = {};
report[section_, label_, pass_, detail_: ""] := (
  AppendTo[$results, {section, label, TrueQ[pass]}];
  Print[If[TrueQ[pass], "  [PASS] ", "  [FAIL] "], label];
  If[detail =!= "", Print["          ", detail]];
);
section[title_] := Print["\n=== ", title, " ==="];

(* At most 4 subkernels for the ParallelTable of the package. *)
LaunchKernels[4];
Print["Loading match2fit from ", $repoDir, " ..."];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

(* Private helpers under test. *)
laurent  = match2fit`Private`laurentCoefficientList;
wcDec    = match2fit`Private`wcDecomposition;
ftp      = match2fit`Private`funcTermPol;
numToYAML = match2fit`Private`numToYAML;
massHandler = match2fit`Private`massHandler;

(* Runs expr and returns {result, list of printed strings}. *)
SetAttributes[withPrints, HoldFirst];
withPrints[expr_] := Module[{r, p},
  {r, p} = Reap[Block[{Print = Sow[StringJoin[ToString /@ {##}]] &}, expr]];
  {r, Flatten[p]}];

(* Sum of the terms of a decomposition, as an expression in vars. *)
rebuild[{coeffs_, shift_}, vars_] :=
  Total[Flatten[{MapIndexed[#1*Times @@ (vars^(#2 - 1 + shift)) &, coeffs, {Length[vars]}]}]];

g = Unique["g"]; g1 = Unique["ga"]; g2 = Unique["gb"];

(* ============================================================== SECTION 1 == *)

section["1. Decomposition helpers"];

(* Polynomials: exactly the old CoefficientList, shift 0. *)
Module[{polys = {
    {3 g^2 + 2 g + 1, {g}}, {0.1 g^4, {g}}, {7, {g}}, {0, {g}}, {0., {g1, g2}},
    {0.3 g1^2 g2 + 2 g2^3 - 1/7 + Pi g1, {g1, g2}}, {(g1 + g2)^3/100, {g1, g2}}}},
  report[1, "polynomials: same coefficients as CoefficientList, no shift",
    AllTrue[polys, laurent @@ # === {CoefficientList @@ #, ConstantArray[0, Length[#[[2]]]]} &]];
];

(* Laurent polynomials: correct coefficients and shift. *)
Module[{e = 0.3 + 0.2/g^2 - 0.5 g^2, d},
  d = laurent[e, {g}];
  report[1, "0.3 + 0.2/g^2 - 0.5 g^2: coefficients {0.2, 0, 0.3, 0, -0.5} from power -2",
    d[[2]] === {-2} && d[[1]] == {0.2, 0, 0.3, 0, -0.5}, ToString[InputForm[d]]];
];
Module[{e = 3 g1^2/g2 + 0.1 g2^2 - 0.4 - 1/(g1 g2^2) + 0.1 g1^2 g2^-2, d},
  d = laurent[e, {g1, g2}];
  report[1, "two couplings with mixed negative powers: shift and reconstruction",
    d[[2]] === {-1, -2} && Chop[Expand[rebuild[d, {g1, g2}] - e]] === 0, ToString[InputForm[d[[2]]]]];
];

(* A. Unexpanded input keeps every term (PR7's funcTermPol kept only the highest power). *)
Module[{t = ftp[0.5*(g^2 - 1/g^2), {g}]},
  report[1, "A. funcTermPol[0.5 (g^2 - 1/g^2)] gives both terms",
    Sort[t] === Sort[{{-0.5, -2}, {0.5, 2}}], ToString[InputForm[t]]];
];
Module[{t = ftp[0.1 g1^2 g2^-2 - 0.3 g1^-2 + 0.7, {g1, g2}]},
  report[1, "A. funcTermPol with two couplings and a constant",
    Sort[t] === Sort[{{-0.3, -2, 0}, {0.7, 0, 0}, {0.1, 2, -2}}], ToString[InputForm[t]]];
];
report[1, "A. funcTermPol[0.1 g^2 + 0.2 g^3/g^5] combines the two powers",
  Sort[ftp[0.1 g^2 + 0.2 g^3/g^5, {g}]] === {{0.1, 2}, {0.2, -2}}];

(* B. Not a Laurent polynomial: error, never silently dropped. *)
Do[
  Module[{r, p},
    {r, p} = withPrints[laurent[e, {g}, "test"]];
    report[1, "B. " <> ToString[InputForm[e]] <> " is an error",
      r === $Failed && AnyTrue[p, StringContainsQ[#, "ERROR"] &]]],
  {e, {g^2/(1 + g^2), 0.5 Sqrt[g] + 0.1 g, 1/g + g/(1 + g^2), Log[g] + 1}}];
report[1, "B. funcTermPol returns $Failed on g^2/(1+g^2)",
  First@withPrints[ftp[g^2/(1 + g^2), {g}]] === $Failed];

(* C. The decomposition is checked against the expression: a wrong
   CoefficientList is caught. *)
Module[{r, p},
  {r, p} = withPrints[Block[{CoefficientList = Function[{e, v}, {1, 2}]}, laurent[g^2 + 3, {g}, "test"]]];
  report[1, "C. a decomposition that doesn't give the expression back is an error",
    r === $Failed && AnyTrue[p, StringContainsQ[#, "doesn't give it back"] &]];
];
SeedRandom[7];
Module[{ok = True, e, d},
  Do[
    e = Sum[RandomReal[{-1, 1}] g1^RandomInteger[{-4, 4}] g2^RandomInteger[{-3, 3}], {6}] + RandomReal[];
    d = laurent[e, {g1, g2}];
    ok = ok && d =!= $Failed && Chop[Expand[rebuild[d, {g1, g2}] - e]] === 0,
    {50}];
  report[1, "C. 50 random Laurent polynomials in two couplings are given back", ok];
];

(* D. Complex coefficients. *)
Module[{r, p},
  {r, p} = withPrints[wcDec[(0.2 + 0.1 I)/g^2, {g}, False, "test"]];
  report[1, "D. a non-negligible imaginary part is an error",
    r === $Failed && AnyTrue[p, StringContainsQ[#, "complex"] &]];
  r = wcDec[(0.2 + 10^-18 I)/g^2 + 0.5 g, {g}, False, "test"];
  report[1, "D. an imaginary part at rounding level is dropped",
    ListQ[r] && r[[2]] === {-2} && FreeQ[r, Complex] && r[[1]] == {0.2, 0, 0, 0.5}, ToString[InputForm[r]]];
  report[1, "D. the same in the Universal (numeric-first) path",
    With[{r2 = wcDec[(0.2 + 10^-18 I)/g^2 + 0.5 g, {g}, True, "test"]},
      ListQ[r2] && r2[[2]] === {-2} && FreeQ[r2, Complex] && r2[[1]] == {0.2, 0, 0, 0.5}]];
];

(* E. Vanishing WCs: CoefficientList gives {{0.}}, {{{0.}}}, ... depending on the
   number of couplings; the printers skip when every coefficient is 0. *)
report[1, "E. a vanishing WC is all zeros for 1 to 4 couplings",
  AllTrue[Range[4], Function[n, AllTrue[Flatten[{First@wcDec[0., Array[Unique["v"] &, n], False]}], # == 0 &]]]];

(* Number format. *)
report[1, "numToYAML writes signed exponents: 1.5e+7, 1.5e-7, 0.25",
  {numToYAML[1.5*^7], numToYAML[1.5*^-7], numToYAML[0.25]} === {"1.5e+7", "1.5e-7", "0.25"}];

(* ----------------------------------------------- shared tools for cards -- *)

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

$silh = FileNameJoin[{$repoDir, "sample_results", "MatchingOutput_CompositeScenario_SILH.dat"}];

(* A number as the cards write it must be a YAML int or float: digits, an
   optional dot, an optional signed exponent. *)
yamlNumberQ[s_String] := StringMatchQ[s, RegularExpression["-?[0-9]+(\\.[0-9]*)?(e[-+][0-9]+)?"]];

(* Reads the constrain entries of a SMEFiT card:
   <|"Op..." -> {{{coupling, coefficient string, power string}, ...} (one term), ...}|>. *)
readSMEFiTcard[file_] := Module[{lines, res = <||>, op = None, terms = {}, cur = {}, i = 1, n},
  lines = StringSplit[Import[file, "Text"], "\n"];
  n = Length[lines];
  While[i <= n,
    Which[
      StringMatchQ[lines[[i]], "  " ~~ Except[" "] ~~ __ ~~ ":"] && i < n && lines[[i + 1]] === "    constrain:",
        op = StringTake[StringTrim[lines[[i]]], {1, -2}]; terms = {}; cur = {}; i += 2,
      op =!= None && StringMatchQ[lines[[i]], ("    - " | "      ") ~~ Except[" " | "-"] ~~ ___ ~~ ":"],
        If[StringStartsQ[lines[[i]], "    - "] && cur =!= {}, AppendTo[terms, cur]; cur = {}];
        AppendTo[cur, {StringTake[StringTrim[StringReplace[lines[[i]], "- " -> ""]], {1, -2}],
          StringDrop[StringTrim[lines[[i + 1]]], 2], StringDrop[StringTrim[lines[[i + 2]]], 2]}];
        i += 3,
      op =!= None && StringStartsQ[lines[[i]], "    max:"],
        If[cur =!= {}, AppendTo[terms, cur]]; res[op] = terms; op = None; i++,
      True, i++]];
  res];

(* Prior range {min, max} (strings) of the parameter name in a SMEFiT card. *)
priorOf[file_, name_] := Module[{lines = StringSplit[Import[file, "Text"], "\n"], i},
  i = FirstPosition[lines, "  " <> name <> ":"];
  If[MissingQ[i], Missing[], i = First[i];
    StringTrim[StringDrop[#, 9]] & /@ lines[[{i + 1, i + 2}]]]];

(* A number written in a card, e.g. 7.9e-6. *)
num[s_String] := ToExpression[StringReplace[s, "e" -> "*^"]];

(* Value of the terms of one WC at the couplings rule list. *)
termsValue[terms_, rules_] := Total[(Times @@ (num[#[[2]]] & /@ #)) *
    (Times @@ ((ToExpression[#[[1]]] /. rules)^num[#[[3]]] & /@ #)) & /@ terms];

(* Largest relative difference between the WCs of dict (op -> expression) and the
   terms of card, over the points given as lists of rules. Returns {difference, op}. *)
worstDiff[dict_, card_, points_] := Last@SortBy[Flatten[Table[
     Module[{w = N[dict[op] /. pt], c = If[KeyExistsQ[card, op], termsValue[card[op], pt], 0]},
       {Abs[w - c]/Max[10^-300, Abs[w], Abs[c]] (* relative *) * Boole[Abs[w - c] > 10^-15], op}],
     {op, Keys[dict]}, {pt, points}], 1], First];

(* The dictionary the cards are printed from, at a given mass. *)
dictAt[file_, mass_, loop_, fla_] := Module[{d, s, rep},
  {d, s, rep} = massHandler[file, mass, loop, fla];
  Chop[d /. rep]];

(* ============================================================== SECTION 2 == *)

section["2. CH SILH, UV scan: SMEFiT and Universal cards (F)"];

Module[{dir, r, p, card, files, dict, ops, wcVal, cardVal, pts, ok, okNum, gSt},
  gSt = ToExpression["gSt"];
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$silh, 10, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiT"}]];
  files = FileNames["*", dir];
  report[2, "SMEFiT: one card, no InvarsFit file, a note about the invariants",
    Length[files] == 1 && StringContainsQ[First[files], "SMEFiT_runcard"] &&
      AnyTrue[p, StringContainsQ[#, "UV invariants"] &], ToString[FileNameTake /@ files]];
  report[2, "SMEFiT: no error or message", !AnyTrue[p, StringContainsQ[#, "ERROR"] &]];
  report[5, "CH SILH: gSt has the prior [0.001, 100]",
    priorOf[First[files], "gSt"] === {"0.001", "100"}, ToString[priorOf[First[files], "gSt"]]];
  report[5, "CH SILH: a warning names gSt and the restricted range",
    AnyTrue[p, StringContainsQ[#, "WARNING"] && StringContainsQ[#, "gSt"] && StringContainsQ[#, "[0.001, 100]"] &]];
  report[5, "CH SILH: only even powers of gSt, so the warning doesn't mention odd powers",
    !AnyTrue[p, StringContainsQ[#, "odd"] &]];
  card = readSMEFiTcard[First[files]];
  report[2, "SMEFiT: every coefficient and power is a YAML number",
    AllTrue[Flatten[Values[card], 1], AllTrue[#, yamlNumberQ[#[[2]]] && yamlNumberQ[#[[3]]] &] &]];
  report[2, "SMEFiT: negative powers of gSt are written",
    MemberQ[Flatten[Values[card], 2][[All, 3]], "-2"]];
  report[2, "SMEFiT: no empty constrain block", AllTrue[Values[card], # =!= {} &]];
  (* Compare with the dictionary at a few values of gSt. *)
  dict = dictAt[$silh, 10, 0, realDiagSMYukas];
  dict = Association[("O" <> StringDrop[printNameWCs[#[[1]]], 1]) -> #[[2]] & /@ dict];
  pts = {{gSt -> 0.37}, {gSt -> 1.3}, {gSt -> 4.1}};
  okNum = worstDiff[dict, card, pts];
  report[2, "SMEFiT: the card gives back every WC of the dictionary (3 values of gSt)",
    okNum[[1]] < 10^-12, "worst relative difference: " <> ToString[okNum]];

  (* Universal format. *)
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[$silh, 10, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "Universal"}]];
  files = FileNames["*", dir];
  report[2, "Universal: one card, no InvarsFit file", Length[files] == 1 && StringContainsQ[First[files], "out_UV_dict"]];
  Module[{lines, ucard = <||>, okFmt = True, worst},
    lines = Select[StringSplit[Import[First[files], "Text"], "\n"], StringMatchQ[#, "c" ~~ __ ~~ " : [" ~~ __] &];
    Do[
      Module[{name = StringTrim[First@StringSplit[l, " : "]], blks},
        blks = StringCases[l, "{" ~~ c : Shortest[__] ~~ "}" :> c];
        blks = StringCases[#, cp : WordCharacter .. ~~ ": [" ~~ a : Shortest[__] ~~ "," ~~ n : Shortest[__] ~~ "]" :> {cp, a, n}] & /@ blks;
        okFmt = okFmt && AllTrue[Flatten[blks, 1], yamlNumberQ[#[[2]]] && yamlNumberQ[#[[3]]] &];
        ucard["O" <> StringDrop[name, 1]] = blks],
      {l, lines}];
    report[2, "Universal: every coefficient and power is a number (no '/', '^' or Complex)", okFmt];
    worst = worstDiff[dict, ucard, pts];
    report[2, "Universal: the card gives back every WC of the dictionary",
      worst[[1]] < 10^-12, "worst relative difference: " <> ToString[worst]];
  ];
];

(* ============================================================== SECTION 3 == *)

section["3. Toy model with three couplings and mixed negative powers (G)"];

(* Built from the SILH input: gSt -> gA, and three WCs rewritten with gA, gB, gC. *)
Module[{data, toy, dir, r, p, files, card, vars, dict, okG, okSingle, okVal, gA, gB, gC, mSt, rules, names},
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
  {r, p} = withPrints[matchResToUVscanCard[toy, 10, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "Toy", "OutputFormat" -> "SMEFiT", "UVinvariants" -> "False"}]];
  files = FileNames["SMEFiT*", dir];
  report[3, "the card is printed without errors", Length[files] == 1 && !AnyTrue[p, StringContainsQ[#, "ERROR"] &]];
  card = readSMEFiTcard[First[files]];
  report[5, "toy: gA, gB, gC (all with negative powers) get [0.001, 100]",
    AllTrue[{"gA", "gB", "gC"}, priorOf[First[files], #] === {"0.001", "100"} &]];
  report[5, "toy: the warning mentions the odd powers (gC^3/(gA gB))",
    AnyTrue[p, StringContainsQ[#, "WARNING"] && StringContainsQ[#, "odd"] &]];
  names = DeleteDuplicates[Flatten[Values[card], 2][[All, 1]]];
  report[3, "the card uses the three couplings gA, gB, gC", Sort[names] === {"gA", "gB", "gC"}, ToString[names]];
  (* G: a coupling at power 0 appears only alone, as the key of a constant term. *)
  okG = AllTrue[Flatten[Values[card], 1], Length[#] == 1 || FreeQ[#[[All, 3]], "0"] &];
  report[3, "G. no coupling is written at power 0 in a term that contains others", okG];
  report[3, "G. only the first coupling of a term carries the coefficient",
    AllTrue[Flatten[Values[card], 1], AllTrue[Rest[#][[All, 2]], # === "1" &] &]];
  report[3, "G. OpW has the term gC^2 without gA and gB",
    MemberQ[card["OpW"], {{"gC", _, "2"}}], ToString[card["OpW"]]];
  report[3, "G. a constant term is written with the first coupling at power 0",
    MemberQ[card["OpG"], {{_, _, "0"}}] && AllTrue[Select[Flatten[Values[card], 1], #[[All, 3]] === {"0"} &], Length[#] == 1 &]];
  (* SMEFiT single-parameter fits keep a term only if the fitted coupling is one
     of its keys (old smefit runner.py). Such a term must then really depend on it,
     unless it is a constant. *)
  okSingle = AllTrue[{"gA", "gB", "gC"}, Function[c,
     AllTrue[Select[Flatten[Values[card], 1], MemberQ[#[[All, 1]], c] &],
       #[[All, 3]] === {"0"} || !MemberQ[Select[#, First[#] === c &][[All, 3]], "0"] &]]];
  report[3, "G. in a single-coupling fit, a kept term depends on that coupling (or is constant)", okSingle];
  (* Values. *)
  dict = dictAt[toy, 10, 0, realDiagSMYukas];
  dict = Association[("O" <> StringDrop[printNameWCs[#[[1]]], 1]) -> #[[2]] & /@ dict];
  okVal = worstDiff[dict, card, {Thread[{gA, gB, gC} -> {0.3, 1.7, -2.2}], Thread[{gA, gB, gC} -> {2.5, -0.4, 0.9}]}];
  report[3, "the card gives back every WC of the dictionary (2 points)", okVal[[1]] < 10^-12,
    "worst relative difference: " <> ToString[okVal]];
];

(* ============================================================== SECTION 4 == *)

section["4. CH SILH, mass-scan cards (H)"];

Module[{dir, r, p, files, card, dict, okVal, gSt, ops, scanCoup = 2},
  gSt = ToExpression["gSt"];
  dir = newDir[];
  {r, p} = withPrints[matchResToMasScanCard[$silh, scanCoup, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "SMEFiT"}]];
  files = FileNames["SMEFiT*", dir];
  report[4, "SMEFiT mass scan at gSt = 2 is printed without errors",
    Length[files] == 1 && !AnyTrue[p, StringContainsQ[#, "ERROR"] &]];
  report[5, "mass scan: the coupling is fixed, so no prior warning",
    !AnyTrue[p, StringContainsQ[#, "prior range"] &]];
  card = readSMEFiTcard[First[files]];
  (* Most WCs go as 1/M^2; Op also has 1/M^4 terms, from the shift of the Higgs
     quartic coupling (reempLamH4) in the SILH input. *)
  Module[{bad = Select[Flatten[Values[card], 1], !(Length[#] == 1 && num[#[[1, 3]]] < 0 && yamlNumberQ[#[[1, 2]]]) &]},
    report[4, "every term is a negative power of the mass with a numeric coefficient", bad === {},
      If[bad === {}, "", "first offending terms: " <> ToString[Take[bad, UpTo[3]]]]]];
  (* The coefficient of 1/M^2 is the WC at M = 1 TeV, with gSt = 2: a + b/4 + 4 c. *)
  dict = dictAt[$silh, 1, 0, realDiagSMYukas];
  dict = Association[("O" <> StringDrop[printNameWCs[#[[1]]], 1]) -> #[[2]] & /@ dict];
  Module[{worst = worstDiff[dict /. gSt -> scanCoup, card, {{ToExpression["m"] -> 1}}]},
    report[4, "the coefficients of the powers of 1/M are the WCs at gSt = 2, including the 1/gSt^2 terms",
      worst[[1]] < 10^-12, "worst relative difference: " <> ToString[worst]]];

  dir = newDir[];
  {r, p} = withPrints[matchResToMasScanCard[$silh, scanCoup, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> "Universal"}]];
  report[4, "Universal mass scan at gSt = 2 is printed without errors",
    Length[FileNames["out_UV_MasScan*", dir]] == 1 && !AnyTrue[p, StringContainsQ[#, "ERROR"] &]];

  Do[
    dir = newDir[];
    {r, p} = withPrints[matchResToMasScanCard[$silh, 0, 0,
        {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "T", "Model" -> "SILH", "OutputFormat" -> fmt}]];
    report[4, "H. " <> fmt <> ": gSt = 0 is an error and no card is written",
      r === $Failed && FileNames["*", dir] === {} && AnyTrue[p, StringContainsQ[#, "ERROR"] &]],
    {fmt, {"SMEFiT", "Universal"}}];
];

(* ============================================================== SECTION 5 == *)

section["5. Prior ranges of the UV couplings"];

(* The checks on the CH and toy cards are made in sections 2-4 and listed under 5.
   Here a model with positive powers only: tree-level Varphi. *)
Module[{dir, r, p, files, fla, cps},
  fla = Join[realDiagSMYukas, {ToExpression["yVarphiD"][i_, j_] :> 0, ToExpression["yVarphiE"][i_, j_] :> 0,
     ToExpression["yVarphiU"][i_, j_] :> KroneckerDelta[i, 3]*KroneckerDelta[j, 3]*ToExpression["yVarphiuf33"],
     ToExpression["lamvarphi"] -> ToExpression["lamvarphi"]}];
  dir = newDir[];
  {r, p} = withPrints[matchResToUVscanCard[FileNameJoin[{$repoDir, "sample_results", "MatchingResult_Varphi_oneloop.dat"}], 8, 0,
      {"UVFlavourAssumption" -> fla, "Collection" -> "T", "Model" -> "Varphi", "OutputFormat" -> "SMEFiT", "UVinvariants" -> "False"}]];
  files = FileNames["SMEFiT*", dir];
  cps = {"lamvarphi", "yVarphiuf33"};
  report[5, "Varphi (positive powers only): couplings keep [-100, 100]",
    Length[files] == 1 && AllTrue[cps, priorOf[First[files], #] === {"-100", "100"} &],
    ToString[If[files === {}, "no card", priorOf[First[files], #] & /@ cps]]];
  report[5, "Varphi (positive powers only): no prior warning", !AnyTrue[p, StringContainsQ[#, "prior range"] &]];
];

(* ============================================================== SECTION 6 == *)

section["6. Committed CH cards"];

Module[{dir, out, model, okAll = True, bad = {}},
  Do[
    dir = newDir[];
    {model, out} = spec[[1 ;; 2]];
    Block[{Print}, matchResToUVscanCard[FileNameJoin[{$repoDir, "sample_results", spec[[3]]}], 10, 0,
      {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "FutureColliders", "Model" -> model,
       "OutputFormat" -> "SMEFiT", "UVinvariants" -> "False"}]];
    Module[{name = "SMEFiT_runcard_FutureColliders_Mod_" <> model <> "_Mass_10_Tree.yaml", committed},
      committed = FileNameJoin[{$repoDir, "sample_cards", "FutureColliders_pseudomodels", out, name}];
      report[6, out <> ", mass 10: the committed card is what the package prints",
        FileExistsQ[committed] && Import[committed, "Text"] === Import[FileNameJoin[{dir, name}], "Text"]]],
    {spec, {{"CompositeHiggs", "CompositeHiggs_ALH", "MatchingOutput_CompositeScenario.dat"},
            {"CompositeHiggsSILH", "CompositeHiggs_SILH", "MatchingOutput_CompositeScenario_SILH.dat"}}}];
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
