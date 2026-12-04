# Acceptance tests of the "SMEFiTv2" output (new SMEFiT)

These scripts check that the cards match2fit writes with
`"OutputFormat" -> "SMEFiTv2"` describe the same model as the old-format
cards (`"OutputFormat" -> "SMEFiT"`) and that the new SMEFiT accepts and runs
them. The Wolfram-side unit tests of the writer are in
`tests/check_smefit_v2.wls`. The rules of the format on the Python side live in
`utilities/m2f_v2.py`, shared with `utilities/write_runcards_v2.py`.

## Requirements

- a conda env with the new SMEFiT installed (`smefit` on its PATH, `jax`,
  `reportengine`, `pandas`, `pyyaml`); its name is `$NEW_SMEFIT_ENV`
  (default `new_smefit`);
- checkouts given by environment variables:

| variable          | what                                                             |
|-------------------|------------------------------------------------------------------|
| `SMEFIT_DATABASE` | smefit_database (datasets, theory tables)                        |
| `NEW_SMEFIT`      | new SMEFiT repository (external chi2 modules, runcard validator) |
| `OLD_SMEFIT`      | old SMEFiT repository (smefit_release), to evaluate old cards    |

## Running

From the repository root:

```bash
# 1. Print the old and new cards of the five cases (tree, 1loop, mass, multi, ch).
#    About 4 minutes, almost all of it the one-loop dictionary.
.claude/bin/wolfram-limited -file tests/smefit_v2/generate_cards.wls /tmp/m2f_v2_cards

# 2. Run the suite on them. generate_cards.wls prints the LABEL:OLD:NEW
#    arguments and the InvarsFit file of the tree case at the end.
export SMEFIT_DATABASE=/path/to/smefit_database NEW_SMEFIT=/path/to/new_smefit OLD_SMEFIT=/path/to/smefit_release
INVARS=tree:/tmp/m2f_v2_cards/tree/new/InvarsFit_1LoopMatching_Model_Varphi_Mass_10_Tree.py \
  bash tests/smefit_v2/run_acceptance.sh /tmp/m2f_v2_acc  tree:OLD:NEW  1loop:OLD:NEW  ...
```

Every python and smefit run is started with `nice -n $NICE` (default 10).
The smoke runs are short (`--quick`: five datasets, no external chi2, fixed
`obs_scale` 91 GeV); `FULL=LABEL` adds one full run with all datasets and the
dynamic scale, which is slow.

## What is checked

| script                  | pass criterion                                                                                                                                                                                                                             |
|-------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `compare_eval_v2.py`    | every WC of the new card (new SMEFiT, JAX) equals the old card (old SMEFiT `CoefficientManager`) to rtol 1e-12 at 41 points; no non-zero WC missing; the `single_free` slice of each coupling equals the full evaluation; finite Jacobian at the baseline |
| `validate_v2_card.py`   | static checks (numbers under PyYAML and ruamel, keys, term grammar of `expr`, `vars`, names, priors, `rge`, actions, files of datasets and external chi2) and new SMEFiT's own `validate_runcard.py --strict`                                     |
| `smoke_run_v2.py`       | a short real `smefit` run (`chi2_scan_table`, or `mass_scan_table` for mass scans) with finite chi2 everywhere                                                                                                                              |
| `check_invarsfit_v2.py` | (with `INVARS`) the InvarsFit file imports only numpy and the standard library, defines `MODEL_SPECS`, `UV_COUPLINGS`, `INVARIANTS`, matches the free couplings of the card, and on a short UltraNest fit writes finite `inv_posterior.json`  |

`convert_v1_to_v2.py` is the reference converter of the format spec: it turns
an old-format card into the SMEFiTv2 card match2fit should write for the same
model (up to the spelling of the numbers), which is handy to cross-check the
Wolfram writer.
