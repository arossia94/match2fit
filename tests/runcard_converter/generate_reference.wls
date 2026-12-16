#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  generate_reference.wls

  Prints, with the match2fit of this repository, each test case in the three
  output formats, so that compare_with_match2fit.py can check that converting
  the Universal dictionary with utilities/convert_runcards.py gives the cards
  match2fit writes itself:

    OUTDIR/<label>/Universal   out_UV_*dict_*.yaml (+ InvarsFit_*.py)
    OUTDIR/<label>/SMEFiT      SMEFiT_runcard_*.yaml   (+ InvarsFit_*.py)
    OUTDIR/<label>/SMEFiTv2    SMEFiTv2_runcard_*.yaml (+ InvarsFit_*.py)
    OUTDIR/data_summary_used.yaml   the datasets match2fit put in the SMEFiT cards

  Cases (sample_results/ of the repository):
    tree      Varphi (MatchingResult_Varphi_oneloop.dat), tree, M = 10, UV invariants
    1loop     the same file at one loop (slow: ~3 min, the one-loop dictionary)
    mass      the same file, mass scan, UV couplings 1, one loop
    multi     Q1+Q7+W (MatchingResult_multiparticle_treelevel.dat), tree, M = 1, 7 couplings
    multimass the same, three different masses {3, 4.5, 2.5}
    ch        Composite Higgs SILH, tree, M = 10 (negative powers of gSt, no invariants)
    chmass    the same, mass scan with UV couplings 0.5
    granada   Granada model 23 (W), tree, M = 2.5, model name that YAML reads as a number

  Usage
  -----
    wolframscript -file tests/runcard_converter/generate_reference.wls OUTDIR [labels...]
  (on Linux, .claude/bin/wolfram-limited -file ... caps the memory)
*******************************************************************************)

$repoDir = ParentDirectory[ParentDirectory[DirectoryName[$InputFileName]]];
SetDirectory[$repoDir];
args = Rest[$ScriptCommandLine];
allLabels = {"tree", "1loop", "mass", "multi", "multimass", "ch", "chmass", "granada"};
If[args === {}, Print["usage: generate_reference.wls OUTDIR [" <> StringRiffle[allLabels, "] ["] <> "]"]; Exit[2]];
outRoot = ExpandFileName[First[args]];
labels = If[Length[args] > 1, Rest[args], allLabels];

LaunchKernels[4];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

(* The card printers write to NotebookDirectory[], which is $Failed outside the front end. *)
Unprotect[NotebookDirectory];

(* The dictionary depends only on the input file and the loop order, so it is
   computed once and shared by the three formats. This only saves time. *)
dictionaryToPrint[file_String, loop_] /; !TrueQ[$inDictCache] :=
  dictionaryToPrint[file, loop] = Block[{$inDictCache = True}, dictionaryToPrint[file, loop]];

realDiagSMYukas = {
  yu[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  yd[i_, j_] :> (KroneckerDelta[j, 1]*KroneckerDelta[i, 1]*yd[1, 1] + KroneckerDelta[j, 2]*KroneckerDelta[i, 2]*yd[2, 2] + KroneckerDelta[j, 3]*KroneckerDelta[i, 3]*yd[3, 3]),
  yl[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3]),
  yubar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  ydbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yd[1, 1] + KroneckerDelta[j, 2] yd[2, 2] + KroneckerDelta[j, 3] yd[3, 3]),
  ylbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3])};
(* Same flavour assumptions as PackageTester.nb and tests/smefit_v2/generate_cards.wls. *)
flaVarphi = Join[realDiagSMYukas, {yVarphiD[i_, j_] :> 0, yVarphiE[i_, j_] :> 0,
   yVarphiU[i_, j_] :> KroneckerDelta[i, 3]*KroneckerDelta[j, 3]*yVarphiuf33, lamvarphi -> lamvarphi}];
flaMulti = {lambdaQ1[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   lambdaQ1bar[i_] :> KroneckerDelta[i, 3]*lamQ1uf[3], lambdaQ7bar[i_] :> KroneckerDelta[i, 3]*lamQ7f3[3],
   gWtiQ[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*0 + KroneckerDelta[i, 2]*0 + KroneckerDelta[i, 3]*gWqf[3, 3]),
   gWtiLe[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[i, 1]*gWLf[1, 1] + KroneckerDelta[i, 2]*gWLf[2, 2] + KroneckerDelta[i, 3]*gWLf[3, 3])};
res[f_] := FileNameJoin[{$repoDir, "sample_results", f}];
granadaFile[kind_] := First[FileNames[kind <> "_Mod_23_*.dat", res["Granada_Collection"]]];

(* label -> function of the output format that prints the card *)
cases = <|
  "tree"      -> (matchResToUVscanCard[res["MatchingResult_Varphi_oneloop.dat"], 10, 0, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "1loop"     -> (matchResToUVscanCard[res["MatchingResult_Varphi_oneloop.dat"], 10, 1, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "1LoopMatching", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "mass"      -> (matchResToMasScanCard[res["MatchingResult_Varphi_oneloop.dat"], 1, 1, "UVFlavourAssumption" -> flaVarphi,
      "Collection" -> "Granada", "Model" -> "Varphi", "OutputFormat" -> #] &),
  "multi"     -> (matchResToUVscanCard[res["MatchingResult_multiparticle_treelevel.dat"], 1, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W", "OutputFormat" -> #] &),
  "multimass" -> (matchResToUVscanCard[res["MatchingResult_multiparticle_treelevel.dat"], {3, 4.5, 2.5}, "tree", "UVFlavourAssumption" -> flaMulti,
      "Collection" -> "MultiParticleCollection", "Model" -> "Q1_Q7_W_NoDegen", "OutputFormat" -> #] &),
  "ch"        -> (matchResToUVscanCard[res["MatchingOutput_CompositeScenario_SILH.dat"], 10, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "FutureColliders", "Model" -> "CompositeHiggsSILH", "OutputFormat" -> #, "UVinvariants" -> "False"] &),
  "chmass"    -> (matchResToMasScanCard[res["MatchingOutput_CompositeScenario_SILH.dat"], 0.5, 0, "UVFlavourAssumption" -> realDiagSMYukas,
      "Collection" -> "FutureColliders", "Model" -> "CompositeHiggsSILH", "OutputFormat" -> #] &),
  "granada"   -> (matchResToUVscanCard[granadaFile["Matching_Result_Tree_Level"], 2.5, 0,
      "UVFlavourAssumption" -> Join[realDiagSMYukas, Get[granadaFile["Flavour_Sym_Cond_SMEFiT_Tree_Level"]]],
      "Collection" -> "Granada", "Model" -> "23", "OutputFormat" -> #] &)
|>;

formats = {"Universal", "SMEFiT", "SMEFiTv2"};
Do[
  If[!KeyExistsQ[cases, label], Print["ERROR: unknown case ", label]; Continue[]];
  Module[{t = <||>, dir},
    Do[
      dir = FileNameJoin[{outRoot, label, fmt}];
      Quiet@DeleteDirectory[dir, DeleteContents -> True];
      CreateDirectory[dir, CreateIntermediateDirectories -> True];
      NotebookDirectory[] := Evaluate[dir <> $PathnameSeparator];
      t[fmt] = Round[First@AbsoluteTiming[cases[label][fmt]], 0.01],
      {fmt, formats}];
    Print[label, ": ", StringRiffle[KeyValueMap[#1 <> " " <> ToString[#2] <> " s" &, t], ", "]]],
  {label, labels}];

(* The datasets match2fit put in the data block of its SMEFiT cards (downloaded at load time, or its
   offline list), in the layout of data_summary.yaml, for convert_runcards.py --data-summary. *)
Module[{ds = match2fit`Private`datasetSMEFiT, str},
  str = OpenWrite[FileNameJoin[{outRoot, "data_summary_used.yaml"}], CharacterEncoding -> "UTF-8"];
  WriteLine[str, "Info: datasets used by match2fit in the SMEFiT cards of generate_reference.wls"];
  KeyValueMap[If[ListQ[#2],
      WriteLine[str, #1 <> ":"];
      Scan[Function[d, WriteLine[str, "  - {name: " <> d["name"] <> ", order: " <> d["order"] <> "}"]], #2]] &, ds];
  Close[str]];
Print["wrote ", outRoot];
CloseKernels[];
