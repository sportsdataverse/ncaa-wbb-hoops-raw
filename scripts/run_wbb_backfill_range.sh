#!/usr/bin/env bash
# Multi-season NCAA WBB backfill campaign: seasons NEWEST-first, chunked capture
# per season until complete, resumable at every level. Wraps run_wbb_backfill.sh
# (discover -> capture -> parse per season).
#
# Transport: capture rides the canary-validated Decodo US-residential sticky
# sessions (NCAA_VENDOR=decodo_patchright by default; creds in the gitignored
# canary_vendors.toml. One exit IP per browser launch; sdv-py moves to an unused
# proxy, or a new session id, after a denial or an aged session, so the
# ~70min/~1400-bundle session ceiling never binds). Discovery (team pages, ~350/season) stays on the sdv-py
# ProxyBonanza browser transport inside run_01_schedules.sh.
#
# SAFE RATE (measured 2026-07): 1-2 capture workers, serial preferred; chunk
# ~1400 bundles per session. A ban/soft-ban hard-stops the chunk; this script
# cools down and retries (bounded), then moves on.
#
# Usage (run in YOUR terminal):
#   ./scripts/run_wbb_backfill_range.sh                 # 2025 down to 2010
#   ./scripts/run_wbb_backfill_range.sh 2025 2020       # 2025 down to 2020
#   CHUNK=1000 COOLDOWN_S=900 ./scripts/run_wbb_backfill_range.sh
#
# Knobs (env-only — retune without code changes):
#   VENDOR=decodo_patchright  canary_vendors.toml transport for capture
#   CHUNK=1400                new bundles per capture session (fresh sticky IP each)
#   WORKERS=1                 capture processes (2 = measured ceiling; never more)
#   COOLDOWN_S=300            pause between successful chunks
#   BAN_COOLDOWN_S=1800       pause after a ban/soft-ban hard-stop
#   MAX_ROUNDS=12             chunk attempts per season before moving on
#
# A round that exits 3 (run_wbb_backfill.sh PARSE_FAILED_RC: capture clean, parse
# failed) is a clean capture round: COOLDOWN_S, never BAN_COOLDOWN_S. The campaign
# reports only unresolved failures (3). Incomplete capture takes priority (1).
# Other errors such as an empty raw tree (2) or a killed worker (137) stop the run.
#
# Watch live:   tail -f logs/backfill_range_<ts>.log
# Ctrl-C:       safe anytime — per-game JSON on disk IS the checkpoint; re-run
#               resumes exactly where it stopped (captured contests are skipped).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT="$(pwd)"
. scripts/_venv.sh || exit 1
export PY

START="${1:-2025}"   # newest season to backfill (ending year; 2025 = 2024-25)
END="${2:-2010}"     # oldest (crosswalk floor is 2009-10 -> season 2010)
VENDOR="${VENDOR:-decodo_patchright}"
CHUNK="${CHUNK:-1400}"
WORKERS="${WORKERS:-1}"
COOLDOWN_S="${COOLDOWN_S:-300}"
BAN_COOLDOWN_S="${BAN_COOLDOWN_S:-1800}"
MAX_ROUNDS="${MAX_ROUNDS:-12}"
PARSE_FAILED_SEASONS=""
INCOMPLETE_SEASONS=""

mkdir -p logs
LOG="logs/backfill_range_$(date +%Y%m%d_%H%M%S).log"
say() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }
say "campaign: seasons ${START}..${END} (desc), vendor=${VENDOR}, chunk=${CHUNK}, workers=${WORKERS}"
say "log -> ${LOG}   (watch: tail -f ${LOG})"

remaining() { # rows in schedule_master for season $1 minus captured raw bundles on disk
  "$PY" -c "
import polars as pl, pathlib
season = '$1'
m = pl.read_parquet('wbb/schedule_master.parquet')
total = m.filter(pl.col('season') == season).height
have = len(list(pathlib.Path('wbb/raw', season).glob('*'))) if pathlib.Path('wbb/raw', season).is_dir() else 0
print(max(total - have, 0) if total else -1)
" 2>/dev/null || echo -1
}

for season in $(seq "$START" -1 "$END"); do
  say "=== season ${season} ==="
  round=0
  parse_failed=0
  while :; do
    round=$((round + 1))
    if [ "$round" -gt "$MAX_ROUNDS" ]; then
      INCOMPLETE_SEASONS+=" $season"
      say "season ${season}: MAX_ROUNDS=${MAX_ROUNDS} reached with $(remaining "$season") remaining -- moving on (re-run later to finish)"
      break
    fi
    before="$(remaining "$season")"
    NCAA_VENDOR="$VENDOR" CHUNK="$CHUNK" WORKERS="$WORKERS" \
      ./scripts/run_wbb_backfill.sh "$season" 2>&1 | tee -a "$LOG"
    rc=${PIPESTATUS[0]}
    left="$(remaining "$season")"
    # rc=3 (run_wbb_backfill.sh PARSE_FAILED_RC): capture was clean and only the parse
    # stage failed. That is not a ban, so the round counts as a clean capture round
    # (cap_rc=0) everywhere below. `remaining` counts captured bundles, not parsed
    # games, so an unparseable bundle cannot keep a season looping: the
    # captured-nothing check below ends it in one round.
    cap_rc="$rc"
    if [ "$rc" -eq 3 ]; then
      cap_rc=0
      parse_failed=1
      say "season ${season}: round ${round} had parse failures (rc=3, not a ban) -- the other games are written"
    elif [ "$rc" -eq 0 ]; then
      parse_failed=0
    elif [ "$rc" -ne 1 ]; then
      say "season ${season}: round ${round} stopped (rc=${rc})"
      echo "EXIT=${rc}" | tee -a "$LOG"
      exit "$rc"
    fi
    # A clean round that captured NOTHING means the remainder is un-capturable,
    # not merely un-captured: every season carries a few pageless/cancelled
    # contests that sit in schedule_master but have no game page and never
    # will. Without this, each season burns MAX_ROUNDS x COOLDOWN_S chasing
    # them -- ~1 idle hour per season, ~13 across a full backfill. Compared
    # before-vs-after so it is caught in ONE round. rc!=0 is excluded: a ban
    # hard-stop also makes no progress but MUST cool down and retry, not skip.
    if [ "$cap_rc" -eq 0 ] && [ "$left" != "-1" ] && [ "$left" = "$before" ] && [ "$left" != "0" ]; then
      say "season ${season}: round ${round} captured nothing (${left} left, un-capturable) -- treating as done"
      break
    fi
    if [ "$left" = "0" ]; then
      if [ "$cap_rc" -ne 0 ]; then
        INCOMPLETE_SEASONS+=" $season"
        say "season ${season}: capture failed despite zero remaining (rc=${rc})"
      else
        say "season ${season}: capture COMPLETE (round ${round})"
      fi
      break
    elif [ "$left" = "-1" ]; then
      # Discovery produced no rows (a bm-verify hard-stop mid-sweep kills the
      # whole season's discover by design). RETRY with the ban cooldown rather
      # than skipping the season -- a skipped season silently never backfills.
      say "season ${season}: no schedule_master rows after discover (round ${round}) -- cooling ${BAN_COOLDOWN_S}s then retrying discover"
      sleep "$BAN_COOLDOWN_S"
      continue
    fi
    if [ "$cap_rc" -ne 0 ]; then
      say "season ${season}: chunk ${round} hard-stopped (rc=${rc}), ${left} remaining -- cooling ${BAN_COOLDOWN_S}s"
      sleep "$BAN_COOLDOWN_S"
    else
      say "season ${season}: chunk ${round} done, ${left} remaining -- cooling ${COOLDOWN_S}s (fresh sticky session next)"
      sleep "$COOLDOWN_S"
    fi
  done
  if [ "$parse_failed" -eq 1 ]; then PARSE_FAILED_SEASONS+=" $season"; fi
done
say "campaign finished ${START}..${END}"
final_rc=0
if [ -n "${PARSE_FAILED_SEASONS}" ]; then
  say "parse failures in season(s):${PARSE_FAILED_SEASONS} -- see logs/parse_*.log; re-run run_03_parse.sh once fixed"
  final_rc=3
fi
if [ -n "${INCOMPLETE_SEASONS}" ]; then
  say "incomplete capture in season(s):${INCOMPLETE_SEASONS} -- re-run to resume"
  final_rc=1
fi
echo "EXIT=${final_rc}" | tee -a "$LOG"
exit "$final_rc"
