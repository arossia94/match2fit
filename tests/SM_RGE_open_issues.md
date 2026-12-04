# SM RGE evolution — open issues

Working notes for the `add_SM_RGEs` branch. Every issue below up to 7 was first reproduced on a
Wolfram 14.2 kernel against the sample results in `sample_results/`.

## Baseline

```
wolframscript -file tests/check_SMRGE_matching_scale.wls
```

Currently **75 passed, 0 failed**. Open issues: 3, 6b, 7, 10 and 11. Issue 1 is fixed by switching the running off for mass-scan cards; running them would need a new card format.

Already fixed on the branch:
- the matching scale is substituted at every loop order (`massHandler` / `massHandlerCusto`,
  [`:254`](../match2fit.wl#L254), [`:261`](../match2fit.wl#L261), [`:279`](../match2fit.wl#L279), [`:287`](../match2fit.wl#L287));
- `flavourSymChecker` is exported again ([`:30`](../match2fit.wl#L30));
- issue 1, mass-scan cards: the SM RGE running is always switched off for them;
- issues 2, 4, 5, 6a, 8 and 9.

---

## 1. Mass-scan cards and the SM RGE running — **fixed: running always off**

A mass-scan card writes each WC as a polynomial in 1/M with fixed numbers. With the running
on, the SM parameters depend on the matching scale μ, which should equal the scanned mass
M. The card cannot express a number that changes with M, so the running and the card
format do not fit together.

Two earlier problems came from this:
- **1a.** The rule `Log[a_] :> 0` ([`:1525`](../match2fit.wl#L1525)), which removes the
  matching logs, also hit the logs inside the argument of the running couplings. This
  gave `0/0`, and the card got `Indeterminate` values.
- **1b.** The running was evaluated at a placeholder scale (1 TeV) that had nothing to do
  with the scanned mass. A later option, `"MaxMass"`, let the user pick that scale
  instead.

**Fix applied**: the running is always switched off for mass-scan cards, whatever the
settings of `setSMRGELoop` and `setSMRGEintegration`.
- `dictPrinterUVmass` ([`:1514`](../match2fit.wl#L1514)) builds the card inside
  `Block[{$loopLevelSMRGE=0,$integLevelSMRGE="None"}, ...]` ([`:1523`](../match2fit.wl#L1523)).
  The global setting comes back unchanged after the card is printed.
- When the running is on, a note says that it is switched off for this card
  ([`:1520`](../match2fit.wl#L1520)).
- The `"MaxMass"` option is removed from `matchResToMasScanCard` and `modelToMasScanCard`.
  The mass upper bound printed in the card is 300 again, as on `v2.0`
  ([`:1584`](../match2fit.wl#L1584)).
- Problem 1a can no longer happen, since no running coupling reaches these cards.

Section 6 of the check prints real mass-scan cards (Q1_U at tree level and S at one loop,
in both output formats). For each one it checks that the card is identical with the running
off, with `integrate` and with `leadinglog`, that the note appears only when the running is
on, that the global setting is kept, and that the mass upper bound is 300.

**Still open**: a mass-scan card with running SM parameters needs a new SMEFiT card format,
one that can express a coefficient that changes with M.

---

## 2. Conjugate Yukawas were not substituted when the RGEs are on — **fixed**

`smCoupsAtMatchingMu` had no rules for `yubar, ydbar, ylbar`, so at one loop they stayed
symbolic and would have been printed as UV fit parameters.

**Fix applied** ([`match2fit.wl:436`](../match2fit.wl#L436)): the three rules are now there, as
`Conjugate[...]` of the matching `yu, yd, yl` value. At m_Z all 54 Yukawa entries agree with
the RGEs-off values. Covered by section 3 of the check.

---

## 3. `yu`/`yd`/`yl`: only the 3-3 entry runs — **open**

In `smCoupsAtMatchingMu` ([`match2fit.wl:435`](../match2fit.wl#L435)) only the 3-3 entry is taken from the running.
Every other entry falls back to the unevolved `y[u][a,b]`, i.e. to its starting value. The same
holds for the conjugates.

This has no effect with the default `flavourOption="SMEFiT3"`, where the first two generations
are zero. With `"SMEFiTcharm"` the charm Yukawa would keep its starting value. The initial
conditions ([`match2fit.wl:410`](../match2fit.wl#L410) onwards) already seed all nine entries of each matrix.

**Not covered by the check.** Worth an assertion that every SM parameter fed to the
matching result comes from the same scale.

---

## 4. `setSMRGELoop` did not change the running — **fixed**

`BuildRGEs` truncated the equations with `SMEFTLoopOrder`, which is defined nowhere. Every loop
order therefore survived, whatever the user asked for.

**Fix applied**: `BuildRGEs` ([`src/tools.m:33`](../src/tools.m#L33)) keeps `LoopParameter`, and
`runSMCouplings` ([`match2fit.wl:387`](../match2fit.wl#L387)) solves the equations truncated to the requested order.
At one loop g1, g2 and g3 match the exact solution to 1 part in 10^7 or better; order 5
reproduces the numbers obtained before the fix. Covered by section 5 of the check.

**To document**: orders 4 and 5 are partial. Among the equations inspected, only those of g3 and
of the 3-3 up and down Yukawas have 4- and 5-loop terms. Those of g1, g2, lambda, m2 and the 3-3
lepton Yukawa stop at 3 loops.

---

## 5. `"leadinglog"` and `"integrate"` were the same thing — **fixed**

`runSMCouplings` never read `$integLevelSMRGE`, so both modes ran the full `NDSolve`.

**Fix applied**: `runSMCouplingsLL` ([`match2fit.wl:395`](../match2fit.wl#L395)) follows DsixTools
(`RGEsMethod == 2`, [`src/tools.m:63`](../src/tools.m#L63)): each parameter is a straight line,
`c(t) = c(t_EW) + β(c(t_EW))·(t − t_EW)` with `t = Log10[μ/GeV]`. Only the 1-loop β functions are
used. They are taken from `RGEsSMt`, which already contain the factor `Log[10]/(16π²)`.

Choices made:
- `leadinglog` sets the loop order to 1, and `setSMRGELoop` refuses higher orders in this mode;
- as in DsixTools, powers of the couplings are not expanded in logs;
- there is no warning when lambda becomes negative, which happens above about 12 TeV with the
  current inputs.

The 500 TeV limit of issue 6a applies here too. Covered by sections 5 and 6 of the check.

---

## 6. The ends of the running range

### 6a. Above 500 TeV — **fixed**

The RGEs are solved up to `$maxScaleSMRGE` = 500 TeV ([`match2fit.wl:323`](../match2fit.wl#L323)). Above it the
`InterpolatingFunction` used to extrapolate silently.

**Fix applied** ([`match2fit.wl:389`](../match2fit.wl#L389)): above 500 TeV the solution at 500 TeV is used, and the card printers
print one warning per card (`warnScaleSMRGE`, [`match2fit.wl:326`](../match2fit.wl#L326)). Only the argument of the running is
capped; the matching logs keep the true matching scale. Covered by section 4 of the check.

Code that uses `dictionaryToPrint` directly gets the capped value but no warning, because the
matching scale is still symbolic there.

### 6b. Below m_Z — **open**

A matching scale below m_Z is still extrapolated silently.

---

## 7. Minor / not blocking

- **`massHandlerCusto` is a near-duplicate of `massHandler`** — the two differ only in
  a comment and still carry `(*/// New function to be modified and tested. ///*)` at
  [`match2fit.wl:264`](../match2fit.wl#L264). Every fix above has to be applied twice
  because of it, including the one already made. Worth collapsing.
- **Symbol resolution depends on the caller's context.** `Symbol[SymbolName[\[Mu]]]` is
  evaluated at call time, so the μ that `massHandler` builds and the μ that
  `runSMCouplings` builds are whatever `$Context` is then. Self-consistent within a
  session, but it means the package cannot be driven from a non-`Global`` context
  without the substitutions silently missing. Not currently failing — flagged only so
  it is a deliberate choice.

---

## 8. Package did not load on Linux — **fixed**

The path to `src/` had a Windows-style backslash, so `tools.m` was not found. It is now built with
`FileNameJoin` and `$PathnameSeparator` ([`match2fit.wl:373`](../match2fit.wl#L373)). Tested on Linux only.

## 9. Wrong sign of the Higgs mass parameter — **fixed**

DsixTools needs m2 > 0, while matchmakereft uses muH^2 < 0. The initial value of `m2` had the wrong
sign, so muH^2 came out positive with the RGEs on. The initial value is now positive
([`match2fit.wl:409`](../match2fit.wl#L409)), and `muH -> I*Sqrt[m2]` ([`match2fit.wl:442`](../match2fit.wl#L442)) gives the sign back.

**Only partly covered by the check**, which makes this comparison at m_Z for every parameter only with `leadinglog`, and just for g3 with
`integrate`. Worth asserting that *every* SM
parameter is the same with the RGEs on and off at m_Z.

## 10. Initial value of the top Yukawa — **to be decided**

The running starts at m_Z from mSM[t] = 172.76 GeV, which gives y_t(m_Z) = 0.992. The example in the
comment above `runSMCouplings` has 0.935 instead. The choice also affects the running of lambda.

## 11. Outdated results — **open**

These were produced before the fixes above and must be remade or removed:
- the two `matching_Result_2HDM_oneloop_smefitbasis_2loopSMRGE*.wxf` files in the repo root, which
  despite their name used every loop order (issue 4);
- the saved outputs under "SM RGEs" in `PackageTester.nb`.
