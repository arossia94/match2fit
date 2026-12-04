#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  generate_CompositeHiggs_cards.wls

  Prints the SMEFiT UV-scan run cards of the two composite Higgs (CH) pseudo-models
  of the FutureColliders collection, for the strong coupling gSt as fit parameter
  and a list of values of the composite mass scale mSt.

    ALH : Accidentally Light Higgs, Eq. 3.20 of 1905.03764 (Table 2 of 1603.03064).
          Input: sample_results/MatchingOutput_CompositeScenario.dat
          Output: sample_cards/FutureColliders_pseudomodels/CompositeHiggs_ALH/
    SILH: Strongly Interacting Light Higgs, Eq. 3.23 of 1905.03764 (Table 2 of
          1603.03064, without the loop suppression of C6).
          Input: sample_results/MatchingOutput_CompositeScenario_SILH.dat
          Output: sample_cards/FutureColliders_pseudomodels/CompositeHiggs_SILH/

  The inputs are not MatchmakerEFT results but hand-written dictionaries in the
  same format. Several WCs carry negative powers of gSt (1/gSt^2), so these cards
  need the negative-power support of the card printers.

  Same calls as the "Composite Higgs scenario" cells of PackageTester.nb on the
  negative-powers-handling branch (PR #7), with the UV invariants switched off:
  the invariant builder only handles positive powers of the UV couplings.

  Usage
  -----
    wolframscript -file utilities/generate_CompositeHiggs_cards.wls [ALH] [SILH] [outdir=<dir>]

  Without arguments both models are printed into sample_cards/. With outdir=<dir>
  the cards go to <dir>/CompositeHiggs_ALH and <dir>/CompositeHiggs_SILH instead.
*******************************************************************************)

$repoDir = ParentDirectory[DirectoryName[$InputFileName]];
SetDirectory[$repoDir];
(* At most 4 subkernels for the ParallelTable of the package. *)
LaunchKernels[4];
Get[FileNameJoin[{$repoDir, "match2fit.wl"}]];

args = Rest[$ScriptCommandLine];
outRoot = FileNameJoin[{$repoDir, "sample_cards", "FutureColliders_pseudomodels"}];
Scan[(outRoot = ExpandFileName[StringDrop[#, 7]]) &, Select[args, StringStartsQ[#, "outdir="] &]];
args = Select[args, !StringStartsQ[#, "outdir="] &];
models = If[args === {}, {"ALH", "SILH"}, args];

(* ALH input not yet validated: it predates the fix of the SILH -> Warsaw basis
   conversion (d8e74bc) and may carry the same bug. *)
If[MemberQ[models, "ALH"],
  Print["WARNING: the ALH input (sample_results/MatchingOutput_CompositeScenario.dat) predates the fix of the SILH -> Warsaw basis conversion (d8e74bc) and may carry the same bug. Its cards are not validated; see sample_cards/FutureColliders_pseudomodels/CompositeHiggs_ALH/README.md."]];

(* Real and diagonal SM Yukawas, as in PackageTester.nb. *)
realDiagSMYukas = {
  yu[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  yd[i_, j_] :> (KroneckerDelta[j, 1]*KroneckerDelta[i, 1]*yd[1, 1] + KroneckerDelta[j, 2]*KroneckerDelta[i, 2]*yd[2, 2] + KroneckerDelta[j, 3]*KroneckerDelta[i, 3]*yd[3, 3]),
  yl[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3]),
  yubar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yu[1, 1] + KroneckerDelta[j, 2] yu[2, 2] + KroneckerDelta[j, 3] yu[3, 3]),
  ydbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yd[1, 1] + KroneckerDelta[j, 2] yd[2, 2] + KroneckerDelta[j, 3] yd[3, 3]),
  ylbar[i_, j_] :> KroneckerDelta[i, j]*(KroneckerDelta[j, 1] yl[1, 1] + KroneckerDelta[j, 2] yl[2, 2] + KroneckerDelta[j, 3] yl[3, 3])};

(* Values of mSt in TeV. *)
masses = Join[Range[2, 10], Range[12, 60, 2]];

modelData = <|
  "ALH"  -> <|"file" -> "MatchingOutput_CompositeScenario.dat",      "model" -> "CompositeHiggs",     "dir" -> "CompositeHiggs_ALH"|>,
  "SILH" -> <|"file" -> "MatchingOutput_CompositeScenario_SILH.dat", "model" -> "CompositeHiggsSILH", "dir" -> "CompositeHiggs_SILH"|>
|>;

(* The card printers write to NotebookDirectory[], which is $Failed outside the
   front end. *)
Unprotect[NotebookDirectory];

(* The dictionary depends only on the input file, the loop order and the SM RGE
   setting, not on the mass, so it is computed once per model and reused for
   every mass. This only saves time; the cards are the same as without it. *)
dictionaryToPrint[file_String, loop_] /; !TrueQ[$inDictCache] :=
  dictionaryToPrint[file, loop] = Block[{$inDictCache = True}, dictionaryToPrint[file, loop]];

Do[
  Module[{d = modelData[mod], dir, t},
    dir = FileNameJoin[{outRoot, d["dir"]}];
    Quiet@CreateDirectory[dir];
    NotebookDirectory[] := dir <> $PathnameSeparator;
    t = First@AbsoluteTiming@Do[
      matchResToUVscanCard[FileNameJoin[{$repoDir, "sample_results", d["file"]}], mass, 0,
        {"UVFlavourAssumption" -> realDiagSMYukas, "Collection" -> "FutureColliders",
         "Model" -> d["model"], "OutputFormat" -> "SMEFiT", "UVinvariants" -> "False"}],
      {mass, masses}];
    Print[mod, ": ", Length[masses], " cards in ", dir, " (", Round[t, 0.1], " s)"]],
  {mod, models}];

CloseKernels[];
