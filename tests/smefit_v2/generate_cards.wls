#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  generate_cards.wls

  Prints, with the match2fit of this repository, the cards of the SMEFiTv2
  acceptance cases: for each case the old-format card ("OutputFormat" ->
  "SMEFiT") and the new one ("SMEFiTv2") from the same input and options,
  in OUTDIR/<label>/old and OUTDIR/<label>/new.

    tree  : MatchingResult_Varphi_oneloop.dat, loop 0, mass 10 TeV
    1loop : the same file, loop 1                     (slow: ~3 min, one-loop dictionary)
    mass  : the same file, mass scan, UV couplings 1, loop 1
    multi : MatchingResult_multiparticle_treelevel.dat, tree, mass 1 TeV
    ch    : MatchingOutput_CompositeScenario_SILH.dat, tree, mass 10 TeV,
            Collection FutureColliders (negative powers of gSt)

  The UV-scan cases with UV invariants (tree, multi) also write the InvarsFit
  file of each format. At the end it prints the arguments of run_acceptance.sh
  and the InvarsFit file of the tree case, for INVARS=tree:<file>.

  Usage
  -----
    .claude/bin/wolfram-limited -file tests/smefit_v2/generate_cards.wls OUTDIR [labels...]
*******************************************************************************)

$repoDir = ParentDirectory[ParentDirectory[DirectoryName[$InputFileName]]];
SetDirectory[$repoDir];
args = Rest[$ScriptCommandLine];
If[args === {}, Print["usage: generate_cards.wls OUTDIR [tree] [1loop] [mass] [multi] [ch]"]; Exit[2]];
outRoot = ExpandFileName[First[args]];
labels = If[Length[args] > 1, Rest[args], {"tree", "1loop", "mass", "multi", "ch"}];

(* At most 4 subkernels for the ParallelTable of the package. *)
LaunchKernels[4];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

(* The card printers write to NotebookDirectory[], which is $Failed outside the front end. *)
Unprotect[NotebookDirectory];

(* The dictionary depends only on the input file and the loop order (and the SM
   RGE setting, unchanged here), so it is computed once and shared by the two
   formats. This only saves time; the cards are the same as without it. *)
dictionaryToPrint[file_String, loop_] /; !TrueQ[$inDictCache] :=
  dictionaryToPrint[file, loop] = Block[{$inDictCache = True}, dictionaryToPrint[file, loop]];

realDiagSMYukas = {
  yu[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  yd[i_, j_] :> (KroneckerDelta[j, 1]*KroneckerDelta[i, 1]*yd[1, 1] + KroneckerDelta[j, 2]*KroneckerDelta[i, 2]*yd[2, 2] + KroneckerDelta[j, 3]*KroneckerDelta[i, 3]*yd[3, 3]),
  yl[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3]),
  yubar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  ydbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yd[1, 1] + KroneckerDelta[j, 2] yd[2, 2] + KroneckerDelta[j, 3] yd[3, 3]),
  ylbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3])};
(* Same flavour assumptions as PackageTester.nb. *)
flaVarphi = Join[realDiagSMYukas, {yVarphiD[i_, j_] :> 0, yVarphiE[i_, j_] :> 0,
   yVarphiU[i_, j_] :> KroneckerDelta[i, 3]*KroneckerDelta[j, 3]*yVarphiuf33, lamvarphi -> lamvarphi}];
flaMulti = {lambdaQ1[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   lambdaQ1bar[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7bar[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   gWtiQ[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*0 + KroneckerDelta[i, 2]*0 + KroneckerDelta[i, 3]*gWqf[3, 3]),
   gWtiLe[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*gWLf[1, 1] + KroneckerDelta[i, 2]*gWLf[2, 2] + KroneckerDelta[i, 3]*gWLf[3, 3])};
res[f_] := FileNameJoin[{$repoDir, "sample_results", f}];

(* label -> function of the output format that prints the card. *)
cases = <|
  "tree"  -> (matchResToUVscanCard[res["MatchingResult_Varphi_oneloop.dat"], 10, 0, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "1loop" -> (matchResToUVscanCard[res["MatchingResult_Varphi_oneloop.dat"], 10, 1, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "mass"  -> (matchResToMasScanCard[res["MatchingResult_Varphi_oneloop.dat"], 1, 1, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "Granada", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "multi" -> (matchResToUVscanCard[res["MatchingResult_multiparticle_treelevel.dat"], 1, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W", "OutputFormat" -> #] &),
  "ch"    -> (matchResToUVscanCard[res["MatchingOutput_CompositeScenario_SILH.dat"], 10, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "FutureColliders", "Model" -> "CompositeHiggsSILH", "OutputFormat" -> #, "UVinvariants" -> "False"] &)
|>;

accArgs = {}; invars = None;
Do[
  Module[{dirs = <||>, t = <||>, card},
    Do[
      dirs[fmt] = FileNameJoin[{outRoot, label, If[fmt === "SMEFiT", "old", "new"]}];
      Quiet@DeleteDirectory[dirs[fmt], DeleteContents -> True];
      CreateDirectory[dirs[fmt], CreateIntermediateDirectories -> True];
      NotebookDirectory[] := Evaluate[dirs[fmt] <> $PathnameSeparator];
      t[fmt] = First@AbsoluteTiming[cases[label][fmt]],
      {fmt, {"SMEFiT", "SMEFiTv2"}}];
    Print[label, ": SMEFiT ", Round[t["SMEFiT"], 0.001], " s, SMEFiTv2 ", Round[t["SMEFiTv2"], 0.001], " s"];
    card = <|"old" -> FileNames["SMEFiT_runcard_*.yaml", dirs["SMEFiT"]], "new" -> FileNames["SMEFiTv2_runcard_*.yaml", dirs["SMEFiTv2"]]|>;
    If[Length[card["old"]] == 1 && Length[card["new"]] == 1,
      AppendTo[accArgs, label <> ":" <> First[card["old"]] <> ":" <> First[card["new"]]],
      Print["ERROR: ", label, ": expected one card per format, got ", card]];
    If[label === "tree",
      invars = FileNames["InvarsFit_*.py", dirs["SMEFiTv2"]];
      invars = If[Length[invars] == 1, First[invars], None]];
  ],
  {label, labels}];

Print["\nrun_acceptance.sh arguments:\n", StringRiffle[accArgs, " "]];
If[StringQ[invars], Print["\nINVARS=tree:", invars]];
CloseKernels[];
