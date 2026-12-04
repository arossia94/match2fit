#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  check_SMRGE_matching_scale.wls

  Regression check for the SM RGE evolution added in the add_SM_RGEs branch.

  What it verifies
  ----------------
  When the SM parameters are evolved with the SM RGEs, the running must be
  evaluated *at the matching scale* of the model being matched, for every
  supported combination of

        {tree-level, one-loop} x {single heavy mass, several heavy masses}

  The governing invariant is:

        switching the SM RGEs on may change the *values* of the SM parameters
        folded into the matching result, but it must not change *which* symbols
        are left free in it.

  Anything still symbolic in the renormalisation scale \[Mu] - or any unevaluated
  InterpolatingFunction - is picked up by Variables[] in dictPrinterUVcoup and
  printed into the run card as if it were a UV fit parameter.

  Sections
  --------
    1. Units and boundary behaviour of the running (TeV <-> GeV, Log10 conventions)
    2. Matching-scale plumbing: does massHandler substitute \[Mu] -> matching scale?
    3. End to end: the RGEs-on dictionary has the same free symbols as RGEs-off
    4. Above the endpoint of the RGEs: running frozen at the endpoint + warning
    5. Do setSMRGELoop / setSMRGEintegration actually change the running?
    6. Mass-scan cards: the SM RGE running is always switched off

  Usage
  -----
    wolframscript -file tests/check_SMRGE_matching_scale.wls

  Exits with status 0 if every check passes, 1 otherwise.
*******************************************************************************)

(* ---------------------------------------------------------------- harness -- *)

$repoDir = ParentDirectory[DirectoryName[$InputFileName]];
SetDirectory[$repoDir];

$results = {};

report[section_, label_, pass_, detail_: ""] := (
  AppendTo[$results, {section, label, pass}];
  Print[If[TrueQ[pass], "  [PASS] ", "  [FAIL] "], label];
  If[detail =!= "", Print["          ", detail]];
);

info[detail_] := Print["  [info] ", detail];

section[title_] := Print["\n=== ", title, " ==="];

(* Symbols are created at run time in the caller's context, so locate them by
   name rather than by an assumed context. *)
muSymbolsIn[expr_] :=
  DeleteDuplicates@Cases[expr, s_Symbol /; SymbolName[s] === "\[Mu]",
                         {0, Infinity}, Heads -> True];

interpFunctionsIn[expr_] :=
  Cases[expr, _InterpolatingFunction, {0, Infinity}, Heads -> True];

(* Free symbols, reduced to their heads: yubar[3,3] -> yubar. *)
freeHeads[expr_] :=
  Sort@DeleteDuplicates@Replace[Variables[expr], a_[b__] :> a, 1];

(* The matching scale massHandler is expected to use. *)
expectedMatchingScale[mass_] :=
  Which[
    ListQ[mass] && Length[mass] > 1, Min[mass],
    ListQ[mass],                     First[mass],
    True,                            mass
  ];

relDiff[a_, b_] := Abs[a - b] / Max[Abs[a], Abs[b], $MinMachineNumber];

(* --------------------------------------------------------------- load-up -- *)

Print["Loading match2fit from ", $repoDir, " ..."];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

$rgeLoopOrder = 2;

rgesOn[]  := (setSMRGEintegration["integrate"]; setSMRGELoop[$rgeLoopOrder];);
rgesOff[] := (setSMRGEintegration["None"]; setSMRGELoop[0];);

rgesOn[];
Print["\nSM RGE settings: loop order = ", statusSMRGE[],
      ", integration = ", integrationSMRGE[]];

(* SM couplings, as folded into the matching result, at a given matching scale
   \[Mu] (in TeV).  This is exactly the object dictionaryToPrint substitutes. *)
smRepAt[muTeV_] :=
  Module[{rep, mu},
    rep = replaceSMparamsMatchMakerEFT;
    mu  = muSymbolsIn[rep];
    If[mu === {}, rep, rep /. (# -> muTeV & /@ mu)]
  ];

smCouplingAt[name_String, muTeV_] :=
  Module[{rep, r},
    rep = smRepAt[muTeV];
    r   = SelectFirst[rep,
            With[{lhs = #[[1]]},
              SymbolName[If[Head[lhs] === Symbol, lhs, Head[lhs]]] === name] &];
    If[MissingQ[r], $Failed, N[r[[2]]]]
  ];

(* ============================================================== SECTION 1 == *)

section["1. Units and boundary behaviour of the running"];

Module[{rep, ifs, domain, mZTeV, g3AtMZ, g3Ref, g1Lo, g1Hi, g3Lo, g3Hi, alphaS1TeV},

  rep = replaceSMparamsMatchMakerEFT;
  ifs = interpFunctionsIn[rep];

  If[ifs === {},
    report[1, "Running produces InterpolatingFunctions", False,
           "replaceSMparamsMatchMakerEFT returned no InterpolatingFunction - "<>
           "is the RGE evolution actually switched on?"];
    ,
    domain = First[ifs][[1]];
    report[1, "Running produces InterpolatingFunctions", True,
           "integration domain in t = Log10[\[Mu]/GeV]: " <> ToString[domain]];

    (* Boundary: at \[Mu] = mZ the evolved couplings must reproduce the inputs.
       This is the check that the TeV -> GeV conversion Log10[10^3 \[Mu]] is right. *)
    mZTeV  = 10^(First[First[domain]]) / 10^3;
    g3AtMZ = smCouplingAt["g3", mZTeV];
    g3Ref  = N[3 Sqrt[131 Pi]/50];   (* the package's own g3(mZ) input *)
    report[1, "g3 at the low end of the running reproduces g3(mZ)",
           NumericQ[g3AtMZ] && relDiff[g3AtMZ, g3Ref] < 10^-6,
           "\[Mu] = " <> ToString[mZTeV] <> " TeV -> g3 = " <> ToString[g3AtMZ] <>
           "   (input g3(mZ) = " <> ToString[g3Ref] <> ")"];
  ];

  g1Lo = smCouplingAt["g1", 1];   g1Hi = smCouplingAt["g1", 10];
  g3Lo = smCouplingAt["g3", 1];   g3Hi = smCouplingAt["g3", 10];

  report[1, "g1 grows and g3 falls between 1 and 10 TeV",
         NumericQ[g1Lo] && NumericQ[g3Lo] && g1Hi > g1Lo && g3Hi < g3Lo,
         "g1: " <> ToString[g1Lo] <> " -> " <> ToString[g1Hi] <>
         " ; g3: " <> ToString[g3Lo] <> " -> " <> ToString[g3Hi]];

  alphaS1TeV = If[NumericQ[g3Lo], g3Lo^2/(4 Pi), $Failed];
  report[1, "alpha_s(1 TeV) lands in a physically sane band [0.075, 0.095]",
         NumericQ[alphaS1TeV] && 0.075 < alphaS1TeV < 0.095,
         "alpha_s(1 TeV) = " <> ToString[alphaS1TeV]];
];

(* ============================================================== SECTION 2 == *)

(* Q1_U rather than S is used for the tree-level single-mass case because its
   tree-level matching result actually contains SM couplings; S's does not, so
   it cannot see a leak at all. *)
$scenarios = {
  <|"tag"  -> "tree-level, single mass",
    "file" -> "sample_results/MatchingResult_Q1_U.dat",
    "mass" -> {3}, "loop" -> 0|>,
  <|"tag"  -> "one-loop, single mass",
    "file" -> "sample_results/MatchingResult_S_oneloop.dat",
    "mass" -> {3}, "loop" -> 1|>,
  <|"tag"  -> "tree-level, several masses",
    "file" -> "sample_results/MatchingResult_multiparticle_treelevel.dat",
    "mass" -> {2, 5, 8}, "loop" -> 0|>,
  <|"tag"  -> "one-loop, several masses",
    "file" -> "sample_results/MatchingResult_EW_Quad_Y_12_32_Custo.dat",
    "mass" -> {4, 6}, "loop" -> 1|>
};

section["2. Matching-scale plumbing (massHandler)"];

$onDict = <||>; $offDict = <||>; $massReemp = <||>;

Do[
  Module[{sc = $scenarios[[i]], t0, out},
    t0 = AbsoluteTime[];
    rgesOn[];
    out = match2fit`Private`massHandler[sc["file"], sc["mass"], sc["loop"], {}];
    $onDict[i]    = out[[1]];
    $massReemp[i] = out[[3]];
    rgesOff[];
    $offDict[i] =
      match2fit`Private`massHandler[sc["file"], sc["mass"], sc["loop"], {}][[1]];
    Print["  [", sc["tag"], "]  built both dictionaries in ",
          Round[AbsoluteTime[] - t0, 0.1], " s"];
  ],
  {i, Length[$scenarios]}];

rgesOn[];

Do[
  Module[{sc = $scenarios[[i]], massReemp, muRules, expected},
    massReemp = $massReemp[i];
    expected  = expectedMatchingScale[sc["mass"]];
    muRules   = Select[massReemp, SymbolName[#[[1]]] === "\[Mu]" &];

    report[2, sc["tag"] <> ": massReemp carries a rule for \[Mu]",
           Length[muRules] === 1,
           "massReemp = " <> ToString[massReemp]];

    If[Length[muRules] === 1,
      report[2, sc["tag"] <> ": \[Mu] is set to the matching scale " <> ToString[expected],
             muRules[[1, 2]] === expected,
             "\[Mu] -> " <> ToString[muRules[[1, 2]]]];
      ,
      report[2, sc["tag"] <> ": \[Mu] is set to the matching scale " <> ToString[expected],
             False,
             "no \[Mu] rule was produced, so the matching scale is never applied"];
    ];
  ],
  {i, Length[$scenarios]}];

(* ============================================================== SECTION 3 == *)

section["3. End to end: switching the RGEs on must not add free symbols"];

Do[
  Module[{sc = $scenarios[[i]], massReemp, onApplied, offApplied,
          leftoverMu, leftoverIF, headsOn, headsOff, declaredUV, extra, nIF},
    massReemp  = $massReemp[i];
    onApplied  = $onDict[i][[All, 2]]  /. massReemp;
    offApplied = $offDict[i][[All, 2]] /. massReemp;

    nIF = Length[interpFunctionsIn[$onDict[i][[All, 2]]]];
    If[nIF === 0,
      info[sc["tag"] <>
           ": no SM coupling enters this matching result, so this scenario "<>
           "cannot detect a leak (checks below are vacuous)"]];

    leftoverMu = muSymbolsIn[onApplied];
    leftoverIF = interpFunctionsIn[onApplied];

    report[3, sc["tag"] <> ": no residual \[Mu] in the dictionary",
           leftoverMu === {},
           If[leftoverMu === {}, "",
              "leftover: " <> ToString[leftoverMu] <>
              "  -- the SM couplings are still symbolic in the matching scale"]];

    report[3, sc["tag"] <> ": no unevaluated InterpolatingFunction in the dictionary",
           leftoverIF === {},
           If[leftoverIF === {}, "",
              ToString[Length[leftoverIF]] <>
              " InterpolatingFunction(s) left unevaluated"]];

    headsOn  = freeHeads[onApplied];
    headsOff = freeHeads[offApplied];

    report[3, sc["tag"] <> ": RGEs on and off leave the same symbols free",
           headsOn === headsOff,
           "off: " <> ToString[headsOff] <> "\n          on : " <> ToString[headsOn]];

    (* dictPrinterUVcoup turns whatever Variables[] returns into run-card
       parameters, so it must contain nothing but declared UV couplings. *)
    declaredUV = parametersListFromMatchingResult[sc["file"], sc["loop"]][[2]];
    extra      = Complement[headsOn, declaredUV];

    report[3, sc["tag"] <> ": no non-UV symbol would reach the run card",
           extra === {},
           If[extra === {}, "free symbols: " <> ToString[headsOn],
              "would be printed as UV fit parameters: " <> ToString[extra]]];
  ],
  {i, Length[$scenarios]}];

(* ============================================================== SECTION 4 == *)

section["4. Matching scale vs. the endpoint the RGEs were integrated to"];

Module[{rep, ifs, domain, tMax, muMaxTeV, heavy, g3Heavy, g3AtMax, warnings, log},
  rep = replaceSMparamsMatchMakerEFT;
  ifs = interpFunctionsIn[rep];

  If[ifs === {},
    report[4, "RGE integration range is known", False, "no InterpolatingFunction found"];
    ,
    domain   = First[ifs][[1]];
    tMax     = Last[First[domain]];
    muMaxTeV = 10^tMax / 10^3;

    report[4, "RGE integration range is known", True,
           "the RGEs are integrated up to \[Mu] = " <> ToString[muMaxTeV] <> " TeV"];

    heavy   = 2 muMaxTeV;
    g3Heavy = Quiet@smCouplingAt["g3", heavy];
    g3AtMax = Quiet@smCouplingAt["g3", muMaxTeV];

    report[4, "above the endpoint, the running is frozen at its endpoint value",
           NumericQ[g3Heavy] && NumericQ[g3AtMax] && relDiff[g3Heavy, g3AtMax] < 10^-8,
           "\[Mu] = " <> ToString[heavy] <> " TeV gives g3 = " <> ToString[g3Heavy] <>
           ", vs g3 = " <> ToString[g3AtMax] <> " at the " <> ToString[muMaxTeV] <>
           " TeV endpoint"];

    (* The warning is printed by the card printers through warnScaleSMRGE. *)
    warnings[scale_] := Block[{log = {}},
      Block[{Print = (AppendTo[log, StringJoin[ToString /@ {##}]] &)},
        match2fit`Private`warnScaleSMRGE[scale]];
      log];
    report[4, "a warning is printed above the endpoint, and only there",
           Length[warnings[heavy]] === 1 && StringContainsQ[First[warnings[heavy]], "WARNING"] &&
           warnings[match2fit`Private`$maxScaleSMRGE] === {} && warnings[10] === {},
           ToString[warnings[heavy]]];

    (* Only the running is capped: the matching logs need the true scale. *)
    report[4, "the matching scale itself is not capped",
           MemberQ[match2fit`Private`massHandler[
             "sample_results/MatchingResult_Q1_U.dat", {heavy}, 0, {}][[3]],
             r_ /; SymbolName[r[[1]]] === "\[Mu]" && r[[2]] === heavy], ""];
  ];
];

(* ============================================================== SECTION 5 == *)

section["5. Do the SM RGE settings actually change the running?"];

Module[{g3One, g3Three, g3Int, g3LL},
  setSMRGELoop[1]; setSMRGEintegration["integrate"];
  g3One = smCouplingAt["g3", 3];

  setSMRGELoop[3]; setSMRGEintegration["integrate"];
  g3Three = smCouplingAt["g3", 3];

  report[5, "setSMRGELoop changes g3(3 TeV)",
         NumericQ[g3One] && NumericQ[g3Three] && relDiff[g3One, g3Three] > 10^-8,
         "g3(3 TeV): 1-loop = " <> ToString[g3One] <>
         " , 3-loop = " <> ToString[g3Three] <>
         If[NumericQ[g3One] && NumericQ[g3Three] && relDiff[g3One, g3Three] <= 10^-8,
            "\n          identical: the loop order never reaches the equations "<>
            "SMRunRGEs integrates", ""]];

  setSMRGELoop[$rgeLoopOrder]; setSMRGEintegration["integrate"];
  g3Int = smCouplingAt["g3", 3];
  setSMRGEintegration["leadinglog"];
  g3LL = smCouplingAt["g3", 3];

  report[5, "setSMRGEintegration changes g3(3 TeV)",
         NumericQ[g3Int] && NumericQ[g3LL] && relDiff[g3Int, g3LL] > 10^-8,
         "g3(3 TeV): integrate = " <> ToString[g3Int] <>
         " , leadinglog = " <> ToString[g3LL] <>
         If[NumericQ[g3Int] && NumericQ[g3LL] && relDiff[g3Int, g3LL] <= 10^-8,
            "\n          identical: the integration mode is never read, both "<>
            "branches run the full NDSolve", ""]];

  rgesOn[];
];

(* Leading-log solution: 1-loop only, c(t) = c(tStart) + beta(tStart)*(t-tStart). *)
Module[{mZ, off, ll, sym, at, names, yuks, slope, g0, cases, order1, order4, endpoint},
  mZ = match2fit`Private`mSM[match2fit`Private`Z];
  at[x_, mu_] := x /. s_Symbol /; SymbolName[s] === "\[Mu]" :> mu;
  names = {"g1", "g2", "g3", "lam", "muH"};
  yuks  = {"yu", "yd", "yl", "yubar", "ydbar", "ylbar"};

  rgesOff[]; off = replaceSMparamsMatchMakerEFT;
  setSMRGELoop[3]; setSMRGEintegration["leadinglog"]; order1 = statusSMRGE[];
  setSMRGELoop[4]; order4 = statusSMRGE[];
  ll = replaceSMparamsMatchMakerEFT;

  report[5, "leadinglog is limited to 1 loop", order1 === 1 && order4 === 1,
         "loop order after 3 -> leadinglog: " <> ToString[order1] <>
         " ; after asking for 4: " <> ToString[order4]];

  report[5, "leadinglog: every SM parameter at mZ equals its RGEs-off value",
         And @@ Table[Abs[N[(Symbol[n] /. off) - at[Symbol[n] /. ll, mZ]]] < 10^-12, {n, names}] &&
         And @@ Flatten@Table[Abs[N[(Symbol[y][i, j] /. off) - at[Symbol[y][i, j] /. ll, mZ]]] < 10^-12,
                              {y, yuks}, {i, 3}, {j, 3}], ""];

  (* A straight line in Log10[mu] with the 1-loop gauge slopes b g^3 Log[10]/(16 Pi^2). *)
  cases = {{"g1", 41/6}, {"g2", -19/6}, {"g3", -7}};
  report[5, "leadinglog: gauge couplings are straight lines with the 1-loop slopes",
         And @@ Table[
           g0    = N[Symbol[c[[1]]] /. off];
           slope = N[c[[2]] g0^3 Log[10]/(16 Pi^2)];
           And @@ Table[relDiff[N[at[Symbol[c[[1]]] /. ll, mu]], g0 + slope N[Log10[mu/mZ]]] < 10^-10,
                        {mu, {1, 10, 400}}], {c, cases}], ""];

  endpoint = match2fit`Private`$maxScaleSMRGE;
  report[5, "leadinglog: frozen above the endpoint too",
         relDiff[N[at[Symbol["g3"] /. ll, 2 endpoint]], N[at[Symbol["g3"] /. ll, endpoint]]] < 10^-12, ""];

  (* Same free symbols as with the RGEs off, and no mu left, at tree level and one loop. *)
  Do[Module[{out, v, voff},
      out  = match2fit`Private`massHandler[sc["file"], {3}, sc["loop"], {}];
      v    = out[[1]][[All, 2]] /. out[[3]];
      voff = If[sc["loop"] === 0, $offDict[1], $offDict[2]][[All, 2]] /. out[[3]];
      report[5, "leadinglog, " <> sc["tag"] <> ": no \[Mu] left and same free symbols as RGEs off",
             muSymbolsIn[v] === {} && freeHeads[v] === freeHeads[voff],
             "off: " <> ToString[freeHeads[voff]] <> " ; leadinglog: " <> ToString[freeHeads[v]]]],
     {sc, $scenarios[[{1, 2}]]}];

  rgesOn[];
];

(* ============================================================== SECTION 6 == *)

section["6. Mass-scan cards: the SM RGE running is always switched off"];

(* A mass-scan card writes each WC as a polynomial in the inverse mass with fixed
   numbers, so the SM parameters cannot change with the scanned mass. The running
   is therefore always switched off for these cards (tests/SM_RGE_open_issues.md,
   issue 1b). The real printer, matchResToMasScanCard, is called here. It writes
   to NotebookDirectory[], which is $Failed outside the front end, so it is
   pointed to a temporary folder. *)
$scanDir = CreateDirectory[];
Unprotect[NotebookDirectory];

(* Prints the cards of one model into a new folder and returns
   {texts of the cards, everything Print-ed while printing them}. *)
printScanCards[file_, loop_, fmt_] :=
  Module[{dir = CreateDirectory[FileNameJoin[{$scanDir, CreateUUID[]}]], printed},
    NotebookDirectory[] := dir <> $PathnameSeparator;
    printed = Reap[Block[{Print = Sow[StringJoin[ToString /@ {##}]] &},
                matchResToMasScanCard[file, 1, loop,
                  {"Collection" -> "Test", "Model" -> "Test", "OutputFormat" -> fmt}]]][[2]];
    (* Universal cards carry the time they were printed, so that line is dropped. *)
    {StringDelete[Import[#, "Text"], RegularExpression["(?m)^# Export date:.*$"]] & /@
       FileNames["*", dir], Flatten[printed]}
  ];

noteQ[printed_] := AnyTrue[printed, StringContainsQ[#, "switched off for mass-scan cards"] &];

$massScanScenarios = {
  <|"tag" -> "tree-level, Q1_U", "file" -> "sample_results/MatchingResult_Q1_U.dat",     "loop" -> 0|>,
  <|"tag" -> "one-loop, S",      "file" -> "sample_results/MatchingResult_S_oneloop.dat", "loop" -> 1|>
};

Do[
  Module[{off, on, settings},
    rgesOff[];
    off = printScanCards[sc["file"], sc["loop"], fmt];
    report[6, sc["tag"] <> ", " <> fmt <> ": a card is printed with the running off",
           Length[off[[1]]] > 0, "files: " <> ToString[Length[off[[1]]]]];
    report[6, sc["tag"] <> ", " <> fmt <> ": no note when the running is off",
           !noteQ[off[[2]]]];
    If[fmt === "SMEFiT",
      report[6, sc["tag"] <> ", SMEFiT: the mass upper bound is 300",
             AllTrue[off[[1]], StringContainsQ[#, "is_mass: true\n    min: 0.1\n    max: 300"] &]]];

    Do[
      If[mode === "leadinglog", setSMRGEintegration["leadinglog"], rgesOn[]];
      settings = {statusSMRGE[], integrationSMRGE[]};
      on = printScanCards[sc["file"], sc["loop"], fmt];
      report[6, sc["tag"] <> ", " <> fmt <> ", " <> mode <> ": the card is the same as with the running off",
             on[[1]] === off[[1]]];
      report[6, sc["tag"] <> ", " <> fmt <> ", " <> mode <> ": a note says the running is switched off",
             noteQ[on[[2]]]];
      report[6, sc["tag"] <> ", " <> fmt <> ", " <> mode <> ": the global setting is kept",
             {statusSMRGE[], integrationSMRGE[]} === settings,
             "before: " <> ToString[settings] <> " ; after: " <>
             ToString[{statusSMRGE[], integrationSMRGE[]}]],
      {mode, {"integrate", "leadinglog"}}];
  ],
  {sc, $massScanScenarios}, {fmt, {"SMEFiT", "Universal"}}];

(* The option "MaxMass" was removed: the running can no longer be switched on for
   mass-scan cards. *)
report[6, "the option \"MaxMass\" no longer exists",
       FreeQ[Options[matchResToMasScanCard], "MaxMass"] &&
       FreeQ[Options[modelToMasScanCard], "MaxMass"]];

DeleteDirectory[$scanDir, DeleteContents -> True];
rgesOn[];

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
  Exit[If[nFail > 0, 1, 0]];
];
