#!/usr/bin/env bash
# User-run launcher: parse captured raw bundles -> combined per-contest JSON.
# Fully offline (reads local raw/*.json.gz only) -- no proxy creds needed.
#
# Fans out PARSE_WORKERS shard processes (default 12). Pass an explicit
# --shard i/N to run exactly one shard instead. Parse skips games whose json
# already exists, so shards never collide and a re-run is always safe.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1   # -> ncaa-wbb-hoops-raw repo root
ROOT="$(pwd)"
. scripts/_venv.sh || exit 1
PARSE_WORKERS="${PARSE_WORKERS:-12}"
# Event-order policy (sdv-py parse_ncaa_bb_game_pbp(order_repairs=True)): R3, game_play_number, the P6
# running score and the rebuilt score + score_rebuilt_flag. On by default; ORDER_REPAIRS_ON=0 turns it off.
# Without --force only contests not yet parsed get the columns, so flip it together with a full re-parse.
ORDER_REPAIRS=()
[[ "${ORDER_REPAIRS_ON:-1}" == "1" ]] && ORDER_REPAIRS=(--order-repairs)

export PYTHONUNBUFFERED=1
export PYTHONIOENCODING=utf-8

mkdir -p logs
LOG="logs/parse_$(date +%Y%m%d_%H%M%S).log"
echo "log -> ${LOG}  (watch: tail -f ${LOG})"

rc=0
if [[ " $* " == *" --shard "* ]]; then
  "$PY" python/ncaa_wbb_03_games_parse.py "${ORDER_REPAIRS[@]}" "$@" 2>&1 | tee -a "${LOG}"
  rc=${PIPESTATUS[0]}
else
  pids=()
  for i in $(seq 0 $((PARSE_WORKERS - 1))); do
    # Each shard writes its OWN log. With every shard appending to one file the
    # writes interleave mid-LINE -- a warning gets spliced by another shard's
    # output and even `grep -c` returns different counts between reads.
    "$PY" python/ncaa_wbb_03_games_parse.py "${ORDER_REPAIRS[@]}" "$@" --shard "${i}/${PARSE_WORKERS}" \
      > "${LOG%.log}.shard${i}.log" 2>&1 &
    pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || rc=$?; done
  # Fold the per-shard logs into the combined one, whole-file, so nothing is
  # spliced and `tail -f ${LOG}` still finds everything in one place.
  for f in "${LOG%.log}".shard*.log; do
    [ -f "$f" ] || continue
    printf '
===== %s =====
' "$(basename "$f")" >> "${LOG}"
    cat "$f" >> "${LOG}"
  done
  tail -3 "${LOG}"
fi
echo "EXIT=${rc}" | tee -a "${LOG}"
# Propagate the worst exit code -- a bare trailing `echo` would mask a
# ban hard-stop as success (it did: the 2026-07-13 backfill reported rc=0).
exit "${rc}"
