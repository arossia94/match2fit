#!/usr/bin/env bash
# Acceptance suite for the match2fit "SMEFiTv2" output format. See README.md.
#
# Usage:
#   run_acceptance.sh WORKDIR LABEL:OLD.yaml:NEW.yaml [LABEL:OLD:NEW ...]
#
# OLD.yaml is what match2fit writes with "OutputFormat"->"SMEFiT" for a model,
# NEW.yaml what it writes with "OutputFormat"->"SMEFiTv2" for the same model and
# options (generate_cards.wls writes both for the required labels tree, 1loop,
# mass, multi, ch, and prints the arguments of this script).
#
# Environment (required):
#   SMEFIT_DATABASE  smefit_database checkout (datasets, theory)
#   NEW_SMEFIT       new SMEFiT checkout (external chi2, runcard validator)
#   OLD_SMEFIT       old SMEFiT checkout (smefit_release), for compare_eval_v2.py
# Environment (optional):
#   NEW_SMEFIT_ENV   conda env with the new smefit installed   (default: new_smefit)
#   NICE             niceness of the python/smefit runs         (default: 10)
#   FULL=LABEL       also run one full (all datasets, external chi2, dynamic
#                    obs_scale) smoke run for that label. Slow.
#   INVARS=LABEL:InvarsFit_xxx.py  short UltraNest fit on that label's NEW card
#                    and run the InvarsFit file on its posterior.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ $# -lt 2 ]; then sed -n '2,25p' "$0"; exit 2; fi
for v in SMEFIT_DATABASE NEW_SMEFIT OLD_SMEFIT; do
  if [ -z "${!v:-}" ]; then echo "run_acceptance.sh: set $v (see README.md)" >&2; exit 2; fi
done
export SMEFIT_DATABASE NEW_SMEFIT OLD_SMEFIT
export PYTHONDONTWRITEBYTECODE=1   # keep utilities/ and tests/ free of __pycache__
WORK="$1"; shift
mkdir -p "$WORK"
PY="nice -n ${NICE:-10} conda run --no-capture-output -n ${NEW_SMEFIT_ENV:-new_smefit} python"
status=0
summary=()
run() {  # name, command...
  local name="$1"; shift
  if "$@" > "$WORK/$name.log" 2>&1; then summary+=("PASS  $name"); else summary+=("FAIL  $name   (see $WORK/$name.log)"); status=1; fi
  tail -n 4 "$WORK/$name.log"
}
for spec in "$@"; do
  IFS=: read -r label old new <<< "$spec"
  echo "=== $label"
  run "${label}_compare"  $PY "$HERE/compare_eval_v2.py" "$old" "$new"
  run "${label}_validate" $PY "$HERE/validate_v2_card.py" "$new"
  if grep -q "mass_scan_table" "$new"; then
    run "${label}_smoke" $PY "$HERE/smoke_run_v2.py" "$new" "$WORK/run_$label" --quick --obs-scale 91.0 --n-points 3 --mass-range 1 20
  else
    run "${label}_smoke" $PY "$HERE/smoke_run_v2.py" "$new" "$WORK/run_$label" --quick --obs-scale 91.0 --n-points 5
  fi
  if [ "${FULL:-}" = "$label" ]; then
    run "${label}_full" $PY "$HERE/smoke_run_v2.py" "$new" "$WORK/full_$label" --n-points 3
  fi
  if [ -n "${INVARS:-}" ] && [ "${INVARS%%:*}" = "$label" ]; then
    run "${label}_ns" $PY "$HERE/smoke_run_v2.py" "$new" "$WORK/ns_$label" --quick --obs-scale 91.0 --ns
    run "${label}_invars" $PY "$HERE/check_invarsfit_v2.py" "${INVARS#*:}" "$WORK/ns_$label/out" --card "$new"
  fi
done
echo; echo "=== summary"; printf '%s\n' "${summary[@]}"
exit $status
