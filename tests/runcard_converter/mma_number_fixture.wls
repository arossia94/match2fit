#!/usr/bin/env wolframscript
(* ::Package:: *)

(*******************************************************************************
  mma_number_fixture.wls

  Writes number_fixture.tsv next to this script: how Mathematica spells machine
  reals in the cards of match2fit. test_number_format.py checks
  utilities/m2f_numbers.py against it, so the Python converters write numbers
  exactly as match2fit does without needing Mathematica.

  Each line:  M <tab> E <tab> numToYAML <tab> v2Num <tab> ToString
  where the number is exactly M*2^E (integers), numToYAML and v2Num are the
  functions of match2fit.wl and ToString is OutputForm, or NA when Mathematica
  writes it on more than one line (|x| >= 1e6 or < 1e-5 after rounding).

  Usage:  wolframscript -file tests/runcard_converter/mma_number_fixture.wls
*******************************************************************************)

numToYAML[x_] := StringReplace[ToString[InputForm[x]], {"*^-" -> "e-", "*^" -> "e+"}];
v2Num[x_] := Block[{y = N[x]}, If[!MachineNumberQ[y], y = SetPrecision[y, MachinePrecision]];
  StringReplace[numToYAML[y], {"." ~~ EndOfString -> ".0", ".e" -> ".0e"}]];
outputForm[x_] := With[{s = ToString[x]}, If[StringContainsQ[s, "\n"], "NA", s]];
exact[x_] := Module[{m, e}, If[x == 0, {0, 0}, {m, e} = MantissaExponent[Abs[x], 2];
   {Sign[x]*Round[m*2^53], e - 53}]];

SeedRandom[20261216];
edges = Join[
  {0., 1., -1., 0.5, 0.25, -0.375, 0.1, 0.2, 0.3, 0.1 + 0.2, 1/3., 2/3., 100., -100., 0.001, 300., 1000., 4000.,
   10000., 2500., 350., 1234.5678, 123456.7, 999999., 1000000., 999999.4, 999999.5, 999999.6, 0.00001, 0.0000099999,
   9.99999*^-6, 0.000015, 0.0000125, 0.0001, 1.*^-6, 1.*^15, 1.*^16, 1.*^21, 1.*^22, 5.*^-324, 2.2250738585072014*^-308,
   1.7976931348623157*^308, 12345678901234567., 0.1234565, 2.0000005, 1.0000005, 0.0000123456789, 1.5*^7, 4.336769502183107*^-7,
   2.194921269514923*^-5, -0.00002194921269514923, 0.003992403055560137, 3.3333333333333335, -0.009506269972938491},
  (* integers and simple fractions, as UV masses, priors and Clebsch-Gordan factors are *)
  N[Range[-20, 20]/16], N[Range[1, 40]/8], 1000. * {0.1, 0.35, 1.5, 2.5, 3, 4.5, 8, 10, 20, 50, 100, 300, 999},
  (* both sides of the switches between positional and exponent notation *)
  Flatten[Table[{x, x (1 + 2^-52), x (1 - 2^-53), -x}, {x, {1.*^-5, 1.*^6, 0.00001, 1000000.}}]]
];
randoms = Table[RandomChoice[{1, -1}] RandomReal[{1, 10}] 10.^RandomInteger[{-30, 30}], {1500}];
(* exact ties at the 6th significant digit, where OutputForm's rounding has no simple rule *)
roundTies = Table[N[(10 RandomInteger[{10^5, 10^6 - 1}] + 5)/10^RandomInteger[{1, 13}]], {200}];
vals = Select[Join[edges, randoms, roundTies], MachineNumberQ];

out = FileNameJoin[{DirectoryName[$InputFileName], "number_fixture.tsv"}];
str = OpenWrite[out, CharacterEncoding -> "UTF-8"];
WriteLine[str, "# M\tE\tnumToYAML\tv2Num\tToString   (x = M*2^E, written by mma_number_fixture.wls with Mathematica " <> $Version <> ")"];
Do[With[{me = exact[x]},
   WriteLine[str, StringRiffle[{ToString[me[[1]]], ToString[me[[2]]], numToYAML[x], v2Num[x], outputForm[x]}, "\t"]]],
  {x, vals}];
Close[str];
Print["wrote ", out, ": ", Length[vals], " numbers"];
