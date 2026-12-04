# SM RGE evolution — open issues

Working notes for the `add_SM_RGEs` branch. Every issue below up to 7 was first reproduced on a
Wolfram 14.2 kernel against the sample results in `sample_results/`.

## Baseline

```
wolframscript -file tests/check_SMRGE_matching_scale.wls
```

Currently **61 passed, 0 failed**. Open issues: 1b (temporary treatment), 3, 6b, 7, 10 and 11.

Already fixed on the branch:
- the matching scale is substituted at every loop order (`massHandler` / `massHandlerCusto`,
  [`:255`](../match2fit.wl#L255), [`:262`](../match2fit.wl#L262), [`:280`](../match2fit.wl#L280), [`:288`](../match2fit.wl#L288));
- `flavourSymChecker` is exported again ([`:31`](../match2fit.wl#L31));
- issue 1a, mass-scan cards no longer print `Indeterminate`;
- issue 1b, temporary treatment: SM RGEs off by default for mass-scan cards, evaluated at a
  user-supplied `"MaxMass"` otherwise;
- issues 2, 4, 5, 6a, 8 and 9.

Section 6 of the check covers issues 1a and 1b: no `Indeterminate`, no
residual μ, no unevaluated `InterpolatingFunction`, the heavy mass stays free in
both modes, `MaxMass->None` leaves the global SM RGE setting untouched, and
`MaxMass->10` genuinely differs numerically from the RGE-forced-off default.

---

## 1. Mass-scan cards are corrupted when the RGEs are on — **highest severity**

`dictPrinterUVmass` was writing `Indeterminate` into the run card. Two independent
causes, both on the same path, both addressed.

### 1a. `Log[a_] :> 0` destroys the interpolant's own argument — **fixed**

[`match2fit.wl:1534`](../match2fit.wl#L1534) forces the explicit matching logs to zero:

```mathematica
dicTotal=dicTotal/.{Log[a_]:>0};
```

With the RGEs on, the SM couplings are `InterpolatingFunction[...][Log[1000 μ]/Log[10]]`.
That rule rewrote the *argument* as well — both `Log[1000 μ]` and the `Log[10]` in the
denominator match `Log[a_]` — giving `0/0`, so the kernel emitted `Power::infy` /
`Infinity::indet` and the WC values came out `Indeterminate`. The
`InterpolatingFunction[...][Indeterminate]` objects then reached `Variables[]` at
[`:1536`](../match2fit.wl#L1536) and were assigned the numeric UV coupling shortly after,
i.e. printed as fit parameters.

Reproduced with `Q1_U` at tree level: 3 `Indeterminate` values. Independent of the
loop level and independent of the matching-scale fix already applied.

**Fix applied** ([`:1532`](../match2fit.wl#L1532)): substitute the μ rule
from `massReemp` and force `N[]` specifically inside any `InterpolatingFunction[...][...]`
call — `//.hf_InterpolatingFunction[arg_] :> hf[N[arg]]` — *before* the log-killing rule
runs, rather than after. Only the interpolant's own argument is forced numeric; the
heavy-mass symbols are left untouched (they are the scan variable and must survive into
the printed card as `1/invM` polynomials).

A first attempt wrapped the whole dictionary in `N[]` instead of targeting the
`InterpolatingFunction` calls specifically; that also silently turned generation
indices like `L2[2]` into `L2[2.]` (`Integer` → `Real`), which would have broken
matching against declared UV coupling names downstream. Caught before landing by
checking `Head /@ (indices)` after the fix — worth remembering as a shape for how
this class of bug hides.

### 1b. The matching scale is frozen at an arbitrary placeholder — **intermediate fix applied**

Not just a bug — a genuine representational gap. Physically, μ must equal the (single)
heavy mass for the fixed-order matching logs to vanish, which is exactly what
[`:1534`](../match2fit.wl#L1534)'s `Log[a_] :> 0` encodes. For a mass scan that means μ
must equal the *scan variable itself* — a symbol, not a number. But `matchResToMasScanCard`
never receives a mass range at all (SMEFiT decides which numeric masses to scan later,
downstream of card generation), and the SMEFiT mass-scan format can only express a WC as a
polynomial in `1/M` with fixed numeric coefficients — it has no way to encode "this
coefficient is itself a transcendental function of `M`" (the RGE-evolved SM couplings are
an `InterpolatingFunction`, not a polynomial). So evaluating the running couplings at any
fixed numeric μ is a real approximation, not an implementation detail to be perfected away;
freezing μ at an arbitrary placeholder value (`1`, from the structural placeholder mass
`massHandler[matchResFile,1,...]` was always called with) was simply the *wrong* choice of
approximation, with nothing behind it.

**Intermediate solution applied**, pending a SMEFiT output format that can express a
μ-dependent coefficient (a proper fix needs a new card format, not a code change here):
- **By default** (`"MaxMass"->None`), the SM RGE evolution is switched off for mass-scan
  cards specifically, regardless of the global `setSMRGELoop`/`setSMRGEintegration`
  setting — done via `Block[{$loopLevelSMRGE=0,$integLevelSMRGE="None"}, massHandler[...]]`
  ([`:1523`](../match2fit.wl#L1523)), which temporarily overrides the two `Protected`
  globals for just that call and is guaranteed to restore them afterward (verified: global
  state unchanged before/after a default-mode call even under `Block`, no `Unprotect`
  leakage). The printed mass upper bound stays the legacy `300`.
- **If the caller opts in** with `"MaxMass"->value`, that value is used as the placeholder
  mass passed to `massHandler` (so μ resolves to it via the existing `massReemp` mechanism)
  *and* becomes the printed mass upper bound ([`:1593`](../match2fit.wl#L1593)). If the SM
  RGEs are on globally, the running couplings are evaluated once at μ = `MaxMass` for the
  whole card. A warning is printed either way (`:1522` for the default, `:1526` for the
  opt-in with RGEs on), stating explicitly that this is an approximation and can be poor for
  wide scan ranges or wherever the true scanned mass sits well below `MaxMass`.

Plumbed through `dictPrinterUVmass` ([`:1515`](../match2fit.wl#L1515), new last parameter),
`matchResToMasScanCard` and `modelToMasScanCard` (new `"MaxMass"` option on both, default
`None`; usage strings at [`:27`](../match2fit.wl#L27) and [`:39`](../match2fit.wl#L39)
document the whole contract, including the "temporary" framing).

Verified end to end by calling the real, file-writing `matchResToMasScanCard` (with
`NotebookDirectory[]` redirected to a scratch directory, since it is `$Failed` headlessly)
and inspecting the actual generated YAML: default card carries `max: 300` and RGE-off
values; `"MaxMass"->10` carries `max: 10` and numerically different values (RGEs on);
`"MaxMass"->10` with RGEs off globally reproduces plain tree-level values. No
`Indeterminate` in any of the three.

Covered by check section 6 (`mass-scan, tree-level` / `mass-scan, one-loop`, each in both
`default` and `MaxMass->10` modes, 18/18 assertions passing): no residual μ, no unevaluated
`InterpolatingFunction`, no `Indeterminate`/`ComplexInfinity`, the heavy mass confirmed
still free in both modes, the global RGE setting confirmed untouched by a default-mode
call, and `MaxMass->10` confirmed to numerically differ from the RGE-forced-off default
(guards against either override silently not taking effect).

**Still to do when the real fix lands:** the `matching_Result_..._generalMu.wxf` results
in the repo root suggest a general-μ form was already being explored — worth checking
whether that is the intended route for the eventual SMEFiT output format that removes the
need for this approximation entirely.

---

## 2. Conjugate Yukawas were not substituted when the RGEs are on — **fixed**

`smCoupsAtMatchingMu` had no rules for `yubar, ydbar, ylbar`, so at one loop they stayed
symbolic and would have been printed as UV fit parameters.

**Fix applied** ([`match2fit.wl:437`](../match2fit.wl#L437)): the three rules are now there, as
`Conjugate[...]` of the matching `yu, yd, yl` value. At m_Z all 54 Yukawa entries agree with
the RGEs-off values. Covered by section 3 of the check.

---

## 3. `yu`/`yd`/`yl`: only the 3-3 entry runs — **open**

In `smCoupsAtMatchingMu` ([`match2fit.wl:436`](../match2fit.wl#L436)) only the 3-3 entry is taken from the running.
Every other entry falls back to the unevolved `y[u][a,b]`, i.e. to its starting value. The same
holds for the conjugates.

This has no effect with the default `flavourOption="SMEFiT3"`, where the first two generations
are zero. With `"SMEFiTcharm"` the charm Yukawa would keep its starting value. The initial
conditions ([`match2fit.wl:411`](../match2fit.wl#L411) onwards) already seed all nine entries of each matrix.

**Not covered by the check.** Worth an assertion that every SM parameter fed to the
matching result comes from the same scale.

---

## 4. `setSMRGELoop` did not change the running — **fixed**

`BuildRGEs` truncated the equations with `SMEFTLoopOrder`, which is defined nowhere. Every loop
order therefore survived, whatever the user asked for.

**Fix applied**: `BuildRGEs` ([`src/tools.m:33`](../src/tools.m#L33)) keeps `LoopParameter`, and
`runSMCouplings` ([`match2fit.wl:388`](../match2fit.wl#L388)) solves the equations truncated to the requested order.
At one loop g1, g2 and g3 match the exact solution to 1 part in 10^7 or better; order 5
reproduces the numbers obtained before the fix. Covered by section 5 of the check.

**To document**: orders 4 and 5 are partial. Among the equations inspected, only those of g3 and
of the 3-3 up and down Yukawas have 4- and 5-loop terms. Those of g1, g2, lambda, m2 and the 3-3
lepton Yukawa stop at 3 loops.

---

## 5. `"leadinglog"` and `"integrate"` were the same thing — **fixed**

`runSMCouplings` never read `$integLevelSMRGE`, so both modes ran the full `NDSolve`.

**Fix applied**: `runSMCouplingsLL` ([`match2fit.wl:396`](../match2fit.wl#L396)) follows DsixTools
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

The RGEs are solved up to `$maxScaleSMRGE` = 500 TeV ([`match2fit.wl:324`](../match2fit.wl#L324)). Above it the
`InterpolatingFunction` used to extrapolate silently.

**Fix applied** ([`match2fit.wl:390`](../match2fit.wl#L390)): above 500 TeV the solution at 500 TeV is used, and the card printers
print one warning per card (`warnScaleSMRGE`, [`match2fit.wl:327`](../match2fit.wl#L327)). Only the argument of the running is
capped; the matching logs keep the true matching scale. Covered by section 4 of the check.

Code that uses `dictionaryToPrint` directly gets the capped value but no warning, because the
matching scale is still symbolic there.

### 6b. Below m_Z — **open**

A matching scale below m_Z is still extrapolated silently.

---

## 7. Minor / not blocking

- **`massHandlerCusto` is a near-duplicate of `massHandler`** — the two differ only in
  a comment and still carry `(*/// New function to be modified and tested. ///*)` at
  [`match2fit.wl:265`](../match2fit.wl#L265). Every fix above has to be applied twice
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
`FileNameJoin` and `$PathnameSeparator` ([`match2fit.wl:374`](../match2fit.wl#L374)). Tested on Linux only.

## 9. Wrong sign of the Higgs mass parameter — **fixed**

DsixTools needs m2 > 0, while matchmakereft uses muH^2 < 0. The initial value of `m2` had the wrong
sign, so muH^2 came out positive with the RGEs on. The initial value is now positive
([`match2fit.wl:410`](../match2fit.wl#L410)), and `muH -> I*Sqrt[m2]` ([`match2fit.wl:443`](../match2fit.wl#L443)) gives the sign back.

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
