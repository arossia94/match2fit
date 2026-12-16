# Python utilities

Python tools that work on match2fit's output without Mathematica. They need
Python 3.8+ and PyYAML.

## From Universal dictionaries to SMEFiT and SMEFiTv2 cards

match2fit writes a model in one of three formats, chosen with the option
`"OutputFormat"` of `matchResToUVscanCard`, `matchResToMasScanCard`,
`modelToUVscanCard` and `modelToMasScanCard`:

| `"OutputFormat"` | files                                                           | for            |
|------------------|-----------------------------------------------------------------|----------------|
| `"Universal"`    | `out_UV_dict_*.yaml`, `out_UV_MasScan_dict_*.yaml` (+ `InvarsFit_*.py`) | any fitter |
| `"SMEFiT"`       | `SMEFiT_runcard_*.yaml` (+ `InvarsFit_*.py`)                    | old SMEFiT     |
| `"SMEFiTv2"`     | `SMEFiTv2_runcard_*.yaml` (+ `InvarsFit_*.py`)                  | new SMEFiT     |

`convert_runcards.py` turns Universal dictionaries into the cards of the other
two formats. The result is the card match2fit writes itself for the same model
and options: `tests/runcard_converter/compare_with_match2fit.py` checks it line
by line on eight models. Only the `Export date` comment differs, and a
`Converted from` comment is added.

```bash
# every dictionary under a folder, both formats, into cards/
python utilities/convert_runcards.py sample_cards/Granada_collection -o cards

# one dictionary, new SMEFiT only, linear EFT (use_quad: false), chi2 scan instead of UltraNest
python utilities/convert_runcards.py out_UV_dict_Coll_Granada_Mod_23_Mass_1_Tree.yaml \
       -f SMEFiTv2 --eft-order NHO --action chi2_scan_table
```

| option             | meaning                                                                                       |
|--------------------|-----------------------------------------------------------------------------------------------|
| `-f`, `--format`   | `SMEFiT`, `SMEFiTv2` or `both` (default)                                                     |
| `-o`, `--outdir`   | output folder (default: next to each dictionary)                                              |
| `--base`           | base runcard of the SMEFiTv2 cards (default `base_runcard_FCCee_v2.yaml`, as match2fit's `"SMEFiTBaseRuncard"`) |
| `--smefit-base`    | base runcard whose data block goes into the SMEFiT cards instead of match2fit's                |
| `--data-summary`   | `data_summary.yaml` (path or URL) for the datasets of match2fit's SMEFiT data block             |
| `--eft-order`      | `HO` (`use_quad: true`) or `NHO` (`use_quad: false`); default: as in the data block           |
| `--action`         | action of the SMEFiTv2 cards instead of `run_ultranest_fit` / `mass_scan_table`                |
| `--no-invars`      | do not convert the InvarsFit files                                                            |
| `--overwrite`      | replace existing cards (by default the converter refuses)                                     |
| `--dry-run`        | only list the files that would be written                                                     |

Notes:

- **Data blocks.** As in match2fit, the SMEFiT cards list every dataset of
  smefit_database's `data_summary.yaml` with placeholder paths. The list comes
  from `--data-summary`, else `$SMEFIT_DATABASE/data_summary.yaml`, else
  GitHub. Offline, it falls back to match2fit's 7 LEP datasets and prints a
  warning. The SMEFiTv2 cards copy their data block from `--base`.
- **InvarsFit files.** The Universal and SMEFiT formats share the same
  InvarsFit file. For SMEFiTv2, the converter rewrites the `InvarsFit_*.py`
  next to a UV-scan dictionary so that it reads the posterior of a new-SMEFiT
  fit. The new file has the same name as the old one, so it is only written
  with `-o` pointing to another folder.
- **Refused cards.** The converter refuses the same cards match2fit refuses:
  - a SMEFiTv2 card whose UV coupling is a Python keyword, a YAML bool/null
    word, a function of the SMEFiT expressions or a SMEFiT operator name;
  - a SMEFiTv2 mass scan with more than one mass.

  A model that can't be converted leaves no file, and the exit status is 1.
- **Inputs.** The input files are never overwritten.

`write_runcards_v2.py DICT OUT` converts a single dictionary into a SMEFiTv2
card. It takes the same options as before and writes the same card as
`convert_runcards.py -f SMEFiTv2`.

## Modules

| module             | what                                                                                          |
|--------------------|-----------------------------------------------------------------------------------------------|
| `m2f_universal.py` | reader of the Universal dictionaries (also the loop order and file names kept in comments)    |
| `m2f_v1.py`        | old SMEFiT cards: the `"SMEFiT"` branch of match2fit's card printers                            |
| `m2f_v2.py`        | SMEFiTv2 cards and InvarsFit files: the `"SMEFiTv2"` branch, shared with `tests/smefit_v2/`      |
| `m2f_numbers.py`   | numbers spelled as Mathematica writes them (`0.25`, `1.`, `4.3e-7`, `1.0e+6`)                  |

These modules follow the printers in `match2fit.wl`. If a printer changes,
change the module too and run `tests/runcard_converter/compare_with_match2fit.py`.

## Other scripts

- `write_runcards.py`: the script of smefit_release's `runcards/uv_models`.
  It writes old-SMEFiT cards from a dictionary with a per-collider base
  runcard (`base_runcard_<collider>.yaml`) and the QCD order given on the
  command line.
- `make_base_runcard_v2.py`: builds `base_runcard_FCCee_v2.yaml` from the
  ESPPU FCC-ee runcard of smefit_database.
- `dictio_Computer_MMEFTout.wl`, `generate_CompositeHiggs_cards.wls`:
  Mathematica scripts (Granada dictionary, Composite Higgs cards).
