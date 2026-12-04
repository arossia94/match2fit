#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  check_degenerate_masses.wls

  Regression check for the limit of equal heavy masses in multi-particle models.

  The problem
  -----------
  Matching results with several heavy particles contain terms such as
  1/(M1^2-M2^2) or Log[M1^2/M2^2]/(M1^2-M2^2). When two masses are given the
  same value (mass = {4,4}, a shorter list padded with its last value, a single
  mass for the whole model, or a mass-scan card) a direct substitution gives
  0/0. match2fit now takes the limit instead (degenerateMassLimit in
  match2fit.wl): each mass equal to an earlier one is shifted by a distinct
  multiple of eps and only the eps^0 term of the Laurent series is kept.

  Sections
  --------
    1. Unit checks of the private helpers (grouping, limits, pole detection)
    2. A real one-loop two-particle result (Phi 1/2 + 3/2, custodial):
         (a) no 0/0, 1/0 or eps left, in every path to the limit
         (b) the limit equals the non-degenerate result at M2 = M1 (1 + delta),
             evaluated with 60 digits
         (c) it does not depend on the eps scheme
         (d) it agrees with the independent matching of the same model with
             a single mass (MatchingResult_EW_Quad_Y_12_32_CustoDegen.dat)
         (e) the same with the SM RGEs on
    3. A synthetic three-particle one-loop result, built from the tree-level
       multi-particle sample by adding loop functions whose limits are known in
       closed form, for every pattern of equal masses
    4. Printed cards (UV scan and mass scan): no Indeterminate, ComplexInfinity
       or eps, and the mass scan of the two-mass result equals the one of the
       single-mass result
    5. Independent reference values (fixtures)

  Fixtures
  --------
  Section 5 reads every *.m file in tests/fixtures/degenerate_masses/ and, if
  set, the file or folder in the environment variable M2F_DEGEN_FIXTURES.
  Each file evaluates (Get) to an Association. Its keys
      {model, M, loop, rge}    model in $fixtureModels below, M in TeV,
                               loop "Tree" | "1Loop",
                               rge "RGEoff" | "RGE2loopIntegrate"
  map to an Association WC -> value, with the package's own WC symbols
  (Global`wwC...) as keys and the UV couplings symbolic. The value is what
  massHandler must return (dicTotal /. massReemp) when every heavy mass is M.
  The key "synthetic_3mass" holds closed-form limits, and other keys are
  ignored. The fixtures shipped with the test (degenerate_limit_fixtures.m)
  come from an independent single-mass matchmakereft run of the same model
  (MatchingResult_EW_Quad_Y_12_32_CustoDegen.dat). With no fixture the section
  is skipped, not failed. To add a model, add its result file to
  $fixtureModels.

  Usage
  -----
    wolframscript -file tests/check_degenerate_masses.wls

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

info[detail_] := Print["  [info] ", detail];

section[title_] := Print["\n=== ", title, " ==="];

(* ------------------------------------------------------------- utilities -- *)

singularQ[expr_] := !FreeQ[expr, Indeterminate | _DirectedInfinity];

(* No symbol left from the eps shift (a Module-local eps$nnn). *)
epsFreeQ[expr_] := FreeQ[expr, s_Symbol /; StringStartsQ[SymbolName[s], "eps"], {0, Infinity}, Heads -> True];

(* Mass symbols and mu that must not survive the substitution. *)
leftoverMassQ[expr_, massSyms_] :=
  !FreeQ[expr, Alternatives @@ massSyms] ||
  !FreeQ[expr, s_Symbol /; SymbolName[s] === "\[Mu]", {0, Infinity}, Heads -> True];

(* Largest difference between the coefficients (as polynomials in the UV
   couplings) of two lists of WCs, relative to the largest coefficient of the
   WC.  Returns {max relative difference, position of the worst WC}. *)
coeffRules[e_, vars_] := If[vars === {}, {{} -> e}, CoefficientRules[e, vars]];
relDiffWC[a_, b_] :=
  Module[{vars, ca, cb, keys, scale},
    vars = Union[Variables[{a, b}]];
    ca = Association[coeffRules[Expand[N[a, 30]], vars]];
    cb = Association[coeffRules[Expand[N[b, 30]], vars]];
    keys = Union[Keys[ca], Keys[cb]];
    scale = Max[Abs[N[Join[Values[ca], Values[cb]]]], 10^-300];
    Max[0, Table[Abs[N[Lookup[ca, Key[k], 0] - Lookup[cb, Key[k], 0]]], {k, keys}]]/scale
  ];
relDiffDict[la_List, lb_List] :=
  Module[{d = MapThread[relDiffWC, {la, lb}]}, {Max[d], First[Ordering[d, -1]]}];

numberSampleQ[mass_] := ListQ[mass] && Length[mass] > 1;

(* Substituted WC values: massHandler's dictionary with its own mass rules. *)
substituted[out_] := out[[1, ;; , 2]] /. out[[3]];

(* --------------------------------------------------------------- load-up -- *)

(* At most 4 parallel subkernels for the package's ParallelTable. *)
LaunchKernels[4];

Print["Loading match2fit from ", $repoDir, " ..."];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

rgesOff[] := (setSMRGEintegration["None"]; setSMRGELoop[0];);
rgesOn[]  := (setSMRGEintegration["integrate"]; setSMRGELoop[2];);
setRGE["Off"] := rgesOff[];
setRGE[{mode_String, n_Integer}] := (setSMRGEintegration[mode]; setSMRGELoop[n];);

rgesOff[];

mh  = match2fit`Private`massHandler;
mhC = match2fit`Private`massHandlerCusto;
$offsetSym = match2fit`Private`$degenerateMassOffset;

(* Alternative eps schemes used for (c): every one gives distinct offsets
   within a group of equal masses. *)
$schemes = {
  "M_k = M + (k-1) eps (default)" -> ((# - 1) &),
  "M_k = M - (k-1) eps"           -> (-(# - 1) &),
  "M_k = M + 3 (k-1)^2 eps"       -> (3 (# - 1)^2 &),
  "M_k = M + (2^(k-1) - 1) eps/7" -> ((2^(# - 1) - 1)/7 &)
};
withScheme[f_, expr_] := Block[{match2fit`Private`$degenerateMassOffset = f}, expr];
SetAttributes[withScheme, HoldRest];

(* ============================================================== SECTION 1 == *)

section["1. Private helpers"];

Module[{x1, x2, x3, x4, x5, e, a, b, c, mu, res, f2, f3, f4, g},
  res = match2fit`Private`degenerateMassShifts[{x1 -> 4, x2 -> 6, x3 -> 4, x4 -> 4., x5 -> 7}, e];
  report[1, "equal masses are grouped (4 == 4.), distinct ones are not shifted",
         res === {x1 -> 4, x3 -> 4 + e, x4 -> 4 + 2 e, x2 -> 6, x5 -> 7},
         ToString[res]];

  (* Second divided difference of g(x) = x Log[x/mu^2]: finite for any pattern
     of equal arguments, 1/(2a) when all three are equal. *)
  g[x_] := x Log[x/mu^2];
  f3 = g[a]/((a - b) (a - c)) + g[b]/((b - a) (b - c)) + g[c]/((c - a) (c - b));
  f2 = (Log[a/mu^2] - Log[b/mu^2])/(a - b);
  f4 = (a + b)/(a - b)^2 - 2 a b Log[a/b]/(a - b)^3;

  res = match2fit`Private`degenerateMassLimit[{f3, f2, f4, a + b},
          {a -> 16, b -> 16, c -> 16}, {mu -> 4}, {"f3", "f2", "f4", "regular"}];
  report[1, "three equal masses: limits of the loop functions are exact",
         res === {{1/32, 1/16, 1/48, 32}, {1, 2, 3}}, ToString[res]];

  res = match2fit`Private`degenerateMassLimit[{f3}, {a -> 16, b -> 16, c -> 36}, {mu -> 4}, {"f3"}][[1, 1]];
  report[1, "two equal masses out of three: f3(a,a,c) is exact",
         TrueQ[Simplify[res - ((g[36] - g[16])/20 - (Log[16/mu^2] + 1))/20 /. mu -> 4] == 0],
         ToString[N[res]]];

  res = match2fit`Private`degenerateMassLimit[{f2, f3}, {a -> 16, b -> 25, c -> 36}, {mu -> 4}, {"f2", "f3"}];
  report[1, "distinct masses: plain substitution, nothing marked as a limit",
         res[[2]] === {} && res[[1]] === ({f2, f3} /. {a -> 16, b -> 25, c -> 36, mu -> 4})];

  res = match2fit`Private`degenerateMassEpsLimit[1/e + 1 + e, e];
  report[1, "a pole that does not cancel is detected", res === {1, False}, ToString[res]];

  res = match2fit`Private`degenerateMassEpsLimit[1.0000000000000002/e - 1./e + 2, e];
  report[1, "rounding noise in the pole of a machine-number expression is accepted",
         res[[2]] && Abs[res[[1]] - 2] < 10^-12, ToString[res]];

  (* Series against Limit on a symbolic mass, as in dictionaryToPrint. *)
  Module[{m, t1, t2, s, l},
    {t1, s} = AbsoluteTiming[match2fit`Private`degenerateMassEpsLimit[f3 /. {a -> m^2, b -> (m + e)^2, c -> (m + 2 e)^2}, e][[1]]];
    {t2, l} = AbsoluteTiming[Limit[f3 /. {a -> m^2, b -> (m + e)^2, c -> (m + 2 e)^2}, e -> 0]];
    report[1, "symbolic mass: Series limit equals Limit (1/(2 m^2))",
           Simplify[s - l] === 0 && Simplify[s - 1/(2 m^2)] === 0,
           "Series " <> ToString[Round[1000 t1]] <> " ms, Limit " <> ToString[Round[1000 t2]] <> " ms"];
  ];
];

(* ============================================================== SECTION 2 == *)

section["2. One-loop two-particle result: Phi(1/2) + Phi(3/2), custodial"];

$custo      = "sample_results/MatchingResult_EW_Quad_Y_12_32_Custo.dat";
$custoDegen = "sample_results/MatchingResult_EW_Quad_Y_12_32_CustoDegen.dat";

Module[{t, outND, out44, out44C, out4, outDeg, symND, ms, mu, nSing, lim44, lim4, ref, d, scheme,
        delta, nearDeg, massSyms, rel, tLim, ruleDeg},

  (* Non-degenerate masses: the dictionary is returned with symbolic masses. *)
  {t, outND} = AbsoluteTiming[mh[$custo, {4, 5}, 1, {}]];
  info["massHandler, masses {4,5}: " <> ToString[Round[t, 0.1]] <> " s"];
  symND    = outND[[1]];
  massSyms = Select[outND[[3, ;; , 1]], SymbolName[#] =!= "\[Mu]" &];
  mu       = First@Select[outND[[3, ;; , 1]], SymbolName[#] === "\[Mu]" &];
  ruleDeg  = Append[Thread[massSyms -> 4], mu -> 4];
  nSing    = Count[Quiet[symND[[;; , 2]] /. ruleDeg], _?singularQ];
  report[2, "the result has WCs that are 0/0 on direct substitution of equal masses",
         nSing > 0, ToString[nSing] <> " of " <> ToString[Length[symND]] <> " WCs"];

  (* (a) every path to the limit *)
  {t, out44} = AbsoluteTiming[mh[$custo, {4, 4}, 1, {}]];
  info["massHandler, masses {4,4}: " <> ToString[Round[t, 0.1]] <> " s"];
  {tLim, lim44} = AbsoluteTiming[match2fit`Private`degenerateMassDictionary[symND, ruleDeg]];
  info["degenerate limit alone (degenerateMassDictionary), masses {4,4}: " <> ToString[Round[1000 tLim]] <> " ms"];
  out44C = mhC[$custo, {4, 4}, 1, {}];
  out4   = mh[$custo, 4, 1, {}];
  Do[
    Module[{vals = substituted[p[[2]]]},
      report[2, "(a) " <> p[[1]] <> ": no 0/0, 1/0, eps, mass or \[Mu] left",
             !singularQ[vals] && epsFreeQ[vals] && !leftoverMassQ[vals, Join[massSyms, {Symbol["m"]}]]]],
    {p, {{"masses {4,4} (\"DegenerateMasses\"->\"False\")", out44},
         {"masses {4,4} (\"DegenerateMasses\"->\"True\")", out44C},
         {"single mass 4 (all masses -> m, symbolic limit)", out4}}}];
  report[2, "(a) \"DegenerateMasses\" True and False give the same dictionary",
         out44C[[1]] === out44[[1]]];
  report[2, "(a) massHandler {4,4} equals degenerateMassDictionary on the symbolic dictionary",
         out44[[1]] === lim44];

  (* (b) the limit is the value of the non-degenerate result at nearby masses *)
  Do[
    nearDeg = SetPrecision[symND[[;; , 2]] /. {massSyms[[1]] -> 4, massSyms[[2]] -> 4 (1 + delta), mu -> 4}, 60];
    rel = relDiffDict[substituted[out44], nearDeg];
    report[2, "(b) limit vs non-degenerate result at M2 = M1 (1 + " <> ToString[delta, InputForm] <> "), 60 digits",
           rel[[1]] < 10 Abs[delta],
           "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]] <> " (WC " <>
             ToString[symND[[rel[[2]], 1]]] <> ")"],
    {delta, {10^-7, -10^-9}}];

  (* (c) independence of the eps scheme *)
  Do[
    d = withScheme[scheme[[2]], match2fit`Private`degenerateMassDictionary[symND, ruleDeg]];
    rel = relDiffDict[substituted[{d, "", ruleDeg}], substituted[out44]];
    report[2, "(c) scheme " <> scheme[[1]] <> ": same limit",
           rel[[1]] < 10^-12, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]],
    {scheme, Rest[$schemes]}];
  rel = relDiffDict[substituted[out4], substituted[out44]];
  report[2, "(c) symbolic limit (single mass m) equals the numerical one (masses {4,4})",
         rel[[1]] < 10^-12, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]];
  Do[
    d = withScheme[scheme[[2]], mh[$custo, 4, 1, {}]];
    rel = relDiffDict[substituted[d], substituted[out4]];
    report[2, "(c) symbolic limit, scheme " <> scheme[[1]] <> ": same limit",
           rel[[1]] < 10^-12, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]],
    {scheme, {$schemes[[2]], $schemes[[3]]}}];

  (* (d) the same model matched with one mass from the start *)
  outDeg = mh[$custoDegen, 4, 1, {}];
  rel = relDiffDict[substituted[out44], substituted[outDeg]];
  report[2, "(d) limit equals the independent single-mass matching (CustoDegen)",
         rel[[1]] < 10^-10,
         "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]] <> " (WC " <>
           ToString[outDeg[[1, rel[[2]], 1]]] <> ")"];
  Do[
    Module[{a = mh[$custo, mm, 1, {}], b = mh[$custoDegen, mm, 1, {}]},
      rel = relDiffDict[substituted[a], substituted[b]];
      report[2, "(d) mass " <> ToString[mm] <> ": limit equals CustoDegen",
             rel[[1]] < 10^-10 && !singularQ[substituted[a]],
             "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]]],
    {mm, {{7.5, 7.5}, {2, 2}}}];
];

(* (e) SM RGEs on: mu enters the running couplings and the matching logs. *)
Module[{outND, out44, outDeg, massSyms, mu, nearDeg, rel},
  rgesOn[];
  outND    = mh[$custo, {4, 5}, 1, {}];
  out44    = mh[$custo, {4, 4}, 1, {}];
  outDeg   = mh[$custoDegen, 4, 1, {}];
  massSyms = Select[outND[[3, ;; , 1]], SymbolName[#] =!= "\[Mu]" &];
  mu       = First@Select[outND[[3, ;; , 1]], SymbolName[#] === "\[Mu]" &];
  report[2, "(e) SM RGEs on: no 0/0, 1/0, eps, mass or \[Mu] left",
         !singularQ[substituted[out44]] && epsFreeQ[substituted[out44]] &&
         !leftoverMassQ[substituted[out44], massSyms] && FreeQ[substituted[out44], _InterpolatingFunction]];
  report[2, "(e) SM RGEs on: the matching scale stays Min[mass] = 4",
         MemberQ[out44[[3]], r_ /; SymbolName[r[[1]]] === "\[Mu]" && r[[2]] == 4]];
  (* With the running on, the SM couplings are machine numbers, so the poles of the
     non-degenerate result cancel only up to ~10^-19/(M1^2-M2^2)^3. Close to the
     degenerate point this rounding residue dominates, which is why the package
     never evaluates there. A moderate splitting is used instead: the difference
     is then O(delta). *)
  nearDeg = SetPrecision[outND[[1, ;; , 2]] /. {massSyms[[1]] -> 4, massSyms[[2]] -> 4 (1 + 10^-4), mu -> 4}, 60];
  rel = relDiffDict[substituted[out44], nearDeg];
  report[2, "(e) SM RGEs on: limit vs non-degenerate result at M2 = M1 (1 + 10^-4)",
         rel[[1]] < 10^-3, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]];
  rel = relDiffDict[substituted[out44], substituted[outDeg]];
  report[2, "(e) SM RGEs on: limit equals the single-mass matching (CustoDegen)",
         rel[[1]] < 10^-10, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]];
  rgesOff[];
];

(* ============================================================== SECTION 3 == *)

section["3. Synthetic three-particle one-loop result"];

(* The tree-level multi-particle sample (masses MQ1, MQ7, MWti -> m1, m2, m3)
   with one-loop terms added whose limits are known in closed form:
     alphaOH    += onelooporder kap1^2   f3(MQ1^2, MQ7^2, MWti^2)
     alphaOHBox += onelooporder kap2^2   f2(MQ1^2, MQ7^2)
     alphaOHD   += onelooporder kap1 kap2 f4(MQ7^2, MWti^2)
   f3 is the second divided difference of x Log[x/mu^2], f2 the first one of
   Log[x/mu^2], f4 = (a+b)/(a-b)^2 - 2ab Log[a/b]/(a-b)^3.  The reference file
   has the same terms with f2, f3 and f4 replaced by their values (exact, closed
   form for equal arguments), so it never needs a limit. *)

$tmpDir = CreateDirectory[];

Module[{base, g, f2, f3, f4, dd1, dd2, fVal, write, synth, configs, massOf, sq, cfg, ref,
        outS, outR, rel, vals, symND, massSyms, mu, nearDeg},
  base = Get["sample_results/MatchingResult_multiparticle_treelevel.dat"];
  g[x_, mu_] := x Log[x/mu^2];
  f3[a_, b_, c_, mu_] := g[a, mu]/((a - b) (a - c)) + g[b, mu]/((b - a) (b - c)) + g[c, mu]/((c - a) (c - b));
  f2[a_, b_, mu_] := (Log[a/mu^2] - Log[b/mu^2])/(a - b);
  f4[a_, b_] := (a + b)/(a - b)^2 - 2 a b Log[a/b]/(a - b)^3;

  (* Closed forms, written independently of the package. *)
  dd1[a_, b_, mu_] := If[a == b, Log[a/mu^2] + 1, (g[a, mu] - g[b, mu])/(a - b)];
  dd2[a_, b_, c_, mu_] := Module[{s = Sort[{a, b, c}]},
    Which[s[[1]] == s[[3]], 1/(2 s[[1]]),
          s[[1]] == s[[2]], (dd1[s[[3]], s[[1]], mu] - dd1[s[[1]], s[[1]], mu])/(s[[3]] - s[[1]]),
          s[[2]] == s[[3]], (dd1[s[[3]], s[[3]], mu] - dd1[s[[1]], s[[3]], mu])/(s[[3]] - s[[1]]),
          True, f3[a, b, c, mu]]];
  fVal = <|"f3" -> dd2, "f2" -> (If[#1 == #2, 1/#1, f2[#1, #2, #3]] &),
           "f4" -> (If[#1 == #2, 1/(3 #1), f4[#1, #2]] &)|>;

  write[name_, t3_, t2_, t4_] := Module[{r = base, path = FileNameJoin[{$tmpDir, name}]},
    r[[3]] = r[[3]] /. {
      (lhs_Symbol -> rhs_) /; SymbolName[lhs] === "alphaOH"    :> (lhs -> rhs + Symbol["onelooporder"] Symbol["kap1"]^2 t3),
      (lhs_Symbol -> rhs_) /; SymbolName[lhs] === "alphaOHBox" :> (lhs -> rhs + Symbol["onelooporder"] Symbol["kap2"]^2 t2),
      (lhs_Symbol -> rhs_) /; SymbolName[lhs] === "alphaOHD"   :> (lhs -> rhs + Symbol["onelooporder"] Symbol["kap1"] Symbol["kap2"] t4)};
    Put[r, path]; path];

  sq = Symbol /@ {"MQ1", "MQ7", "MWti"};
  synth = write["synth.dat", f3[sq[[1]]^2, sq[[2]]^2, sq[[3]]^2, Symbol["\[Mu]"]],
                f2[sq[[1]]^2, sq[[2]]^2, Symbol["\[Mu]"]], f4[sq[[2]]^2, sq[[3]]^2]];
  report[3, "synthetic file: the masses are read as {MQ1, MQ7, MWti}",
         parametersListFromMatchingResult[synth, 1][[1]] === sq,
         ToString[parametersListFromMatchingResult[synth, 1][[1]]]];
  Module[{d = mh[synth, {3, 5, 7}, 1, {}], n},
    n = Count[Quiet[d[[1, ;; , 2]] /. (Append[Thread[Most[d[[3, ;; , 1]]] -> 4], Last[d[[3, ;; , 1]]] -> 4])], _?singularQ];
    report[3, "synthetic file: the added WCs are 0/0 on direct substitution of equal masses", n >= 3, ToString[n] <> " WCs"]];

  (* The masses as massHandler sees them (padding with the last value). *)
  massOf[mass_] := If[numberSampleQ[mass], PadRight[mass, 3, Last[mass]], {1, 1, 1} First[Flatten[{mass}]]];

  configs = {{4, 4, 4}, {4, 4, 6}, {4, 6, 4}, {6, 4, 4}, {4, 6}, {6, 6, 6.}, 4};
  Do[
    Module[{mv = massOf[cfg], mu0},
      mu0 = Min[Flatten[{cfg}]];
      ref = write["ref.dat", fVal["f3"][mv[[1]]^2, mv[[2]]^2, mv[[3]]^2, mu0],
                  fVal["f2"][mv[[1]]^2, mv[[2]]^2, mu0], fVal["f4"][mv[[2]]^2, mv[[3]]^2]];
      outS = mh[synth, cfg, 1, {}];
      outR = mh[ref, cfg, 1, {}];
      vals = substituted[outS];
      rel  = relDiffDict[vals, substituted[outR]];
      report[3, "masses " <> ToString[cfg] <> ": finite, eps-free, equal to the closed-form limits",
             !singularQ[vals] && epsFreeQ[vals] && rel[[1]] < 10^-12,
             "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]];
    ],
    {cfg, configs}];

  (* "DegenerateMasses" -> "True" path, and the eps schemes *)
  outS = mh[synth, {4, 4, 6}, 1, {}];
  report[3, "masses {4,4,6}: massHandlerCusto gives the same dictionary",
         mhC[synth, {4, 4, 6}, 1, {}][[1]] === outS[[1]]];
  Do[
    Do[
      Module[{a = withScheme[scheme[[2]], mh[synth, cfg, 1, {}]], b = mh[synth, cfg, 1, {}]},
        rel = relDiffDict[substituted[a], substituted[b]];
        report[3, "masses " <> ToString[cfg] <> ", scheme " <> scheme[[1]] <> ": same limit",
               rel[[1]] < 10^-12, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]]],
      {scheme, Rest[$schemes]}],
    {cfg, {{4, 4, 4}, 4}}];

  (* (b) against the non-degenerate result close to three equal masses *)
  symND    = mh[synth, {3, 5, 7}, 1, {}];
  massSyms = Select[symND[[3, ;; , 1]], SymbolName[#] =!= "\[Mu]" &];
  mu       = First@Select[symND[[3, ;; , 1]], SymbolName[#] === "\[Mu]" &];
  nearDeg  = SetPrecision[symND[[1, ;; , 2]] /. {massSyms[[1]] -> 4, massSyms[[2]] -> 4 (1 + 10^-9),
                                                 massSyms[[3]] -> 4 (1 - 2 10^-9), mu -> 4}, 60];
  rel = relDiffDict[substituted[mh[synth, {4, 4, 4}, 1, {}]], nearDeg];
  report[3, "masses {4,4,4}: limit vs non-degenerate result at {4, 4(1+10^-9), 4(1-2 10^-9)}",
         rel[[1]] < 10^-7, "max relative difference " <> ToString[ScientificForm[rel[[1]], 3]]];

  (* A model where the 0/0 is not cancelled (e.g. heavy-heavy mixing) must stop
     the computation with an ERROR, not give a wrong card. *)
  Module[{bad = write["bad.dat", 1/(sq[[1]]^2 - sq[[2]]^2), 0, 0], printed, aborted},
    aborted = False;
    printed = Flatten[Reap[Block[{Print = Sow[StringJoin[ToString /@ {##}]] &},
                CheckAbort[mh[bad, {4, 4, 6}, 1, {}], aborted = True]]][[2]]];
    report[3, "a pole that does not cancel stops the computation with an ERROR",
           aborted && AnyTrue[printed, StringContainsQ[#, "ERROR"] && StringContainsQ[#, "finite limit"] &]];
  ];
];

(* ============================================================== SECTION 4 == *)

section["4. Printed cards"];

Unprotect[NotebookDirectory];
printCards[fun_, file_, arg_, loop_, fmt_] :=
  Module[{dir = CreateDirectory[FileNameJoin[{$tmpDir, CreateUUID[]}]], printed},
    NotebookDirectory[] := dir <> $PathnameSeparator;
    printed = Reap[Block[{Print = Sow[StringJoin[ToString /@ {##}]] &},
                fun[file, arg, loop, Join[{"Collection" -> "Test", "Model" -> "Test", "OutputFormat" -> fmt},
                  (* The UV-scan printers expand every WC with CoefficientList over all the
                     couplings, and the tree-level invariant builder is slow too: with the 21
                     couplings of this model a one-loop card takes hours. Only the couplings
                     that enter the WCs needing the limit are kept, and the invariants (tree
                     level, no limit involved) are not printed. *)
                  If[fun === matchResToUVscanCard,
                    {"UVinvariants" -> "False",
                     "UVFlavourAssumption" -> Thread[Symbol /@ {"L3", "L8", "L10", "L11", "L14", "L15", "L16", "L17",
                                                                "L18", "L19", "L20", "L21", "L22", "L23"} -> 0]}, {}]]]]][[2]];
    StringDelete[Import[#, "Text"], RegularExpression["(?m)^# (Export date|Matching results address):.*$"]] & /@
      FileNames["*", dir]
  ];
(* "eps$" is the Module-local shift parameter; "lepsilon" in SMEFiT cards is legitimate. *)
cleanCardQ[texts_] := AllTrue[texts, StringFreeQ[#, {"Indeterminate", "ComplexInfinity", "Infinity", "eps$"}] &];

(* Numbers in a card, for a comparison up to rounding. *)
cardNumbers[text_] := ToExpression /@ StringReplace[
    StringCases[text, RegularExpression["-?[0-9]+\\.[0-9]*(e-?[0-9]+)?"]], "e" -> "*^"];
(* The Universal mass-scan card lists the masses of the matching result in its
   "UV couplings" line, which legitimately differs between the two files. *)
cardSkeleton[text_] := StringReplace[StringDelete[text, RegularExpression["(?m)^UV couplings :.*$"]],
    RegularExpression["-?[0-9]+\\.[0-9]*(e-?[0-9]+)?"] -> "#"];

Module[{texts, a, b},
  Do[
    texts = printCards[matchResToUVscanCard, $custo, {4, 4}, 1, fmt];
    report[4, "UV scan, masses {4,4}, one loop, " <> fmt <> ": cards printed and clean",
           Length[texts] >= 1 && cleanCardQ[texts], "files: " <> ToString[Length[texts]]];
    texts = printCards[matchResToUVscanCard, $custo, 4, 1, fmt];
    report[4, "UV scan, single mass 4, one loop, " <> fmt <> ": cards printed and clean",
           Length[texts] >= 1 && cleanCardQ[texts]];
    a = printCards[matchResToMasScanCard, $custo, 1, 1, fmt];
    b = printCards[matchResToMasScanCard, $custoDegen, 1, 1, fmt];
    report[4, "mass scan, one loop, " <> fmt <> ": card printed and clean",
           Length[a] == 1 && cleanCardQ[a]];
    report[4, "mass scan, one loop, " <> fmt <> ": same card as the single-mass matching (up to rounding)",
           Length[a] == Length[b] == 1 &&
           cardSkeleton[a[[1]]] === cardSkeleton[b[[1]]] &&
           Max[0, Abs[cardNumbers[a[[1]]] - cardNumbers[b[[1]]]]/Max[10^-300, Max[Abs[cardNumbers[b[[1]]]]]]] < 10^-8],
    {fmt, {"Universal", "SMEFiT"}}];
];

(* ============================================================== SECTION 5 == *)

section["5. Independent reference values (fixtures)"];

$fixtureModels = <|
  "EW_Quad_Y_12_32_Custo"   -> "sample_results/MatchingResult_EW_Quad_Y_12_32_Custo.dat",
  "multiparticle_treelevel" -> "sample_results/MatchingResult_multiparticle_treelevel.dat"|>;
$fixtureLoop = <|"Tree" -> 0, "1Loop" -> 1|>;
$fixtureRGE  = <|"RGEoff" -> "Off", "RGE2loopIntegrate" -> {"integrate", 2}|>;
$fixtureTol  = 10^-10;

$fixtureFiles = Join[
  FileNames["*.m", FileNameJoin[{$repoDir, "tests", "fixtures", "degenerate_masses"}]],
  With[{env = Environment["M2F_DEGEN_FIXTURES"]},
    Which[!StringQ[env], {}, DirectoryQ[env], FileNames["*.m", env], FileExistsQ[env], {env}, True, {}]]];

(* Compares massHandler's output with a fixture, WC by WC, over the package's own keys. *)
checkFixture[label_, out_, ref_Association] :=
  Module[{vals = substituted[out], keys = out[[1, ;; , 1]], missing, rel},
    missing = Select[keys, !KeyExistsQ[ref, #] &];
    rel = Table[{keys[[i]], relDiffWC[vals[[i]], ref[keys[[i]]]]}, {i, Length[keys]}];
    rel = Select[rel, KeyExistsQ[ref, #[[1]]] &];
    report[5, label <> ": " <> ToString[Length[rel]] <> " WCs",
           missing === {} && !singularQ[vals] && epsFreeQ[vals] && Max[rel[[;; , 2]]] < $fixtureTol,
           If[missing =!= {}, "WCs missing from the fixture: " <> ToString[missing] <> "; ", ""] <>
           "worst " <> ToString[MaximalBy[rel, Last][[1, 1]]] <> ": relative difference " <>
           ToString[ScientificForm[Max[rel[[;; , 2]]], 3]]]];

If[$fixtureFiles === {},
  info["no fixture found (tests/fixtures/degenerate_masses/ or $M2F_DEGEN_FIXTURES): section skipped"],
  Do[
    Module[{fx = Get[ff], cases, syn},
      cases = Select[Keys[fx], ListQ[#] && Length[#] == 4 && KeyExistsQ[$fixtureModels, #[[1]]] &];
      info[FileNameTake[ff] <> ": " <> ToString[Length[cases]] <> " cases"];
      Do[
        Module[{file = $fixtureModels[k[[1]]], M = k[[2]], loop = $fixtureLoop[k[[3]]], n, tag},
          n   = Length[parametersListFromMatchingResult[file, loop][[1]]];
          tag = StringRiffle[ToString /@ k, " / "];
          setRGE[$fixtureRGE[k[[4]]]];
          (* every heavy mass given explicitly, "DegenerateMasses" -> "False" and "True" *)
          checkFixture[tag <> ", mass " <> ToString[ConstantArray[M, n]], mh[file, ConstantArray[M, n], loop, {}], fx[k]];
          If[k[[1]] === "EW_Quad_Y_12_32_Custo" && k[[3]] === "1Loop",
            checkFixture[tag <> ", mass " <> ToString[ConstantArray[M, n]] <> ", massHandlerCusto",
                         mhC[file, ConstantArray[M, n], loop, {}], fx[k]]];
          (* a single mass for the whole model (all masses -> m, symbolic limit) *)
          checkFixture[tag <> ", single mass " <> ToString[M], mh[file, M, loop, {}], fx[k]];
          (* a short list, padded with its last value *)
          If[n > 2, checkFixture[tag <> ", padded mass " <> ToString[{M, M}], mh[file, {M, M}, loop, {}], fx[k]]];
          rgesOff[];
        ],
        {k, cases}];
      (* Closed-form limits of the three-mass loop function. *)
      syn = Lookup[fx, "synthetic_3mass", <||>];
      Module[{a, b, c, mu, f3, got},
        f3 = a Log[a/mu^2]/((a - b) (a - c)) + b Log[b/mu^2]/((b - a) (b - c)) + c Log[c/mu^2]/((c - a) (c - b));
        Do[
          If[KeyExistsQ[syn, p[[1]]],
            got = match2fit`Private`degenerateMassLimit[{f3}, p[[2]], {mu -> 4}, {"f3"}][[1, 1]];
            report[5, "synthetic_3mass, " <> p[[1]] <> ": " <> ToString[syn[p[[1]]], InputForm],
                   TrueQ[FullSimplify[got - syn[p[[1]]]] == 0], "got " <> ToString[got, InputForm]]],
          {p, {{"M=mu=4, all equal", {a -> 16, b -> 16, c -> 16}},
               {"masses {4,4,6}, mu=4", {a -> 16, b -> 16, c -> 36}}}}];
      ];
    ],
    {ff, $fixtureFiles}]
];

DeleteDirectory[$tmpDir, DeleteContents -> True];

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
