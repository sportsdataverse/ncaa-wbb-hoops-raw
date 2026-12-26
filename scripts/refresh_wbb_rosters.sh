#!/usr/bin/env bash
# Off-season refresh of the season just finished: fetch its team roster pages again,
# so the coach records and rosters on them are the final ones. Run from the DROPLET
# CRONTAB, a few times between the end of the tournament (April) and October. The daily
# driver saves each page once, in early November, and never fetches it again.
# Twin of ncaa-mbb-hoops-raw/scripts/refresh_mbb_rosters.sh.
#
#   run:    NCAA_VENDOR=decodo_patchright ./scripts/refresh_wbb_rosters.sh
#   watch:  tail -f logs/refresh_wbb_rosters_$(date -u +%Y%m%d).log
#   check:  ./scripts/refresh_wbb_rosters.sh --print-plan   # season + date, then exit, offline
#
# A page saved on or after REFRESH_BEFORE is left alone. That date defaults to the first
# of this month, so schedule each round on two days in a row: the second one fetches only
# what the first missed, and nothing at all when it missed nothing.
#
# Tunables (env only):
#   WBB_SEASON       season to refresh (default: from the date; refused in Nov-Mar)
#   REFRESH_BEFORE   YYYY-MM-DD        (default: the first of this month)
#
# SAFE RATE: one worker, about 365 pages. NCAA_VENDOR must be set, as for the daily driver.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# The season just finished, as its END year: April to October, the current year.
M=$((10#$(date +%m)))
if [ -n "${WBB_SEASON:-}" ]; then
  SEASON="${WBB_SEASON}"
elif [ "$M" -ge 4 ] && [ "$M" -le 10 ]; then
  SEASON=$(date +%Y)
else
  echo "ERROR: a season is being played (November to March); set WBB_SEASON to refresh one anyway" >&2
  exit 2
fi
REFRESH_BEFORE="${REFRESH_BEFORE:-$(date +%Y)-$(date +%m)-01}"
if [ "${1:-}" = "--print-plan" ]; then echo "${SEASON} ${REFRESH_BEFORE}"; exit 0; fi

if [ -z "${NCAA_VENDOR:-}" ]; then
  echo "ERROR: NCAA_VENDOR must be set for a cron run (e.g. decodo_patchright)" >&2
  exit 2
fi
export PYTHONUNBUFFERED=1
export PYTHONIOENCODING=utf-8

. scripts/_venv.sh || exit 2
"$PY" -c "import sportsdataverse" || {
  echo "ERROR: ${PY} cannot import sportsdataverse -- run 'uv sync --frozen --all-extras --all-groups' in $(pwd); refusing to scrape" >&2
  exit 2
}

LOG="logs/refresh_wbb_rosters_$(date -u +%Y%m%d).log"
mkdir -p logs
{
  echo "[$(date -u '+%F %T')Z] roster refresh start: season=${SEASON} before=${REFRESH_BEFORE} vendor=${NCAA_VENDOR}"
  rc_total=0
  # A stopped capture still leaves whole pages behind, so the season file is rebuilt and
  # committed either way; the exit status keeps the failure.
  bash scripts/run_04_rosters.sh --season "${SEASON}" --refresh-before "${REFRESH_BEFORE}" || { echo "WARN rosters rc=$?"; rc_total=1; }
  bash scripts/run_05_datasets.sh --season "${SEASON}" --what rosters || { echo "WARN datasets rc=$?"; rc_total=1; }
  # A player added since November needs an ESPN id too. Non-fatal, as in the daily driver.
  bash scripts/run_07_player_xwalk.sh --seasons "${SEASON}" || echo "WARN player xwalk rc=$? (non-fatal)"
  echo "[$(date -u '+%F %T')Z] roster refresh stages done (rc_total=${rc_total})"
  exit "$rc_total"
} 2>&1 | tee -a "$LOG"
STAGE_RC="${PIPESTATUS[0]}"

SUBJECT="NCAA WBB Raw Update (Start: ${SEASON} End: ${SEASON}) roster refresh" ONESHOT=1 SETTLE=0 PUSH=1 \
  bash scripts/run_autocommit.sh || STAGE_RC=1

echo "[$(date -u '+%F %T')Z] roster refresh done EXIT=${STAGE_RC}" | tee -a "$LOG"
exit "$STAGE_RC"
