# Tests of the runcard converter

These tests check that `utilities/convert_runcards.py` gives, from a Universal
dictionary, the SMEFiT and SMEFiTv2 cards (and InvarsFit files) match2fit
writes itself.

| file                          | what                                                                                                   | needs        |
|-------------------------------|--------------------------------------------------------------------------------------------------------|--------------|
| `test_number_format.py`       | `utilities/m2f_numbers.py` spells numbers as Mathematica, on the ~1900 numbers of `number_fixture.tsv`   | Python       |
| `test_convert_runcards.py`    | reader, writers and command line: negative powers, constant and zero WCs, mass scans, several masses, refused names, InvarsFit files, no overwriting, every committed dictionary | Python |
| `compare_with_match2fit.py`   | end to end: converted cards = match2fit's cards, line by line                                            | Python + the output of `generate_reference.wls` |
| `generate_reference.wls`      | prints the eight reference cases with match2fit in the three formats                                     | Mathematica  |
| `mma_number_fixture.wls`      | writes `number_fixture.tsv`                                                                              | Mathematica  |

Only PyYAML is needed, no SMEFiT installation.

```bash
# unit tests (seconds)
python3 -m unittest discover -s tests/runcard_converter -v

# end to end (about 12 minutes, almost all of it the one-loop dictionary of the "mass" case)
wolframscript -file tests/runcard_converter/generate_reference.wls /tmp/m2f_ref
python3 tests/runcard_converter/compare_with_match2fit.py /tmp/m2f_ref
```

`generate_reference.wls` takes case labels after the output folder to run
only some of them:

| label       | model                                                    | what it covers                              |
|-------------|----------------------------------------------------------|---------------------------------------------|
| `tree`      | Varphi, tree, M = 10                                     | UV scan with UV invariants                  |
| `1loop`     | Varphi, one loop, M = 10                                 | one-loop dictionary (slow)                  |
| `mass`      | Varphi, mass scan, couplings 1, one loop                 | mass scan                                   |
| `multi`     | Q1 + Q7 + W, tree, M = 1                                 | 7 couplings                                 |
| `multimass` | Q1 + Q7 + W, tree, M = {3, 4.5, 2.5}                     | several masses (`Mass_342`, titles)         |
| `ch`        | Composite Higgs SILH, tree, M = 10                       | negative powers of gSt, no invariants       |
| `chmass`    | Composite Higgs SILH, mass scan, couplings 0.5           | non-integer coupling value in names/titles  |
| `granada`   | Granada model 23 (W), tree, M = 2.5                      | non-integer mass; model name YAML reads as a number |

`compare_with_match2fit.py` ignores two comment lines: `Export date`, and the
`Converted from` comment the converter adds. It allows numbers to differ
within a relative 1e-12. The Universal format rounds the WCs to machine
numbers before decomposing them and the other formats after, so the last digit
of a coefficient could differ. On the eight cases every line is identical.

The SMEFiT cards are converted with the dataset list match2fit used
(`OUTDIR/data_summary_used.yaml`, written by `generate_reference.wls`), so the
comparison does not depend on the network.
