#!/usr/bin/env bash
# User-run launcher (stage 07): NCAA player_id <-> ESPN athlete_id crosswalk.
#
#   ./scripts/run_07_player_xwalk.sh --seasons 2026            # ending year
#   ./scripts/run_07_player_xwalk.sh --seasons 2026 --dry-run  # rates only
#
# OFFLINE except one load_wbb_player_boxscore release read per season; no proxy.
# Reads wbb/rosters/parquet/{season}.parquet (stage 05), which already carries
# espn_team_id; writes wbb/xwalk/espn_athlete_id/{season}.json.
#
# Watch live:   tail -f logs/player_xwalk_<ts>.log
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT="$(pwd)"
. scripts/_venv.sh || exit 1
export PYTHONUNBUFFERED=1 PYTHONIOENCODING=utf-8

mkdir -p logs
LOG="logs/player_xwalk_$(date +%Y%m%d_%H%M%S).log"
echo "log -> ${LOG}  (watch: tail -f ${LOG})"
"$PY" python/ncaa_wbb_07_player_xwalk_build.py --root "${ROOT}" "$@" 2>&1 | tee -a "${LOG}"
rc=${PIPESTATUS[0]}
echo "EXIT=${rc}" | tee -a "${LOG}"
exit "${rc}"
