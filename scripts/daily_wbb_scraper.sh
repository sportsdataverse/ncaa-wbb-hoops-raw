#!/usr/bin/env bash
# Daily in-season driver for NCAA WBB, run from the DROPLET CRONTAB.
# Twin of ncaa-mbb-hoops-raw/scripts/daily_mbb_scraper.sh -- composes the
# existing numbered stages (01 schedules -> 02 games capture -> 03 parse ->
# 04 rosters -> 05 datasets); it does NOT reimplement them, and a backfill is
# the same stages via run_wbb_backfill.sh, not a parallel impl.
#
# Season is END-year (2027 = 2026-27), same as wehoop-wbb-raw -- confirmed by
# reading the committed 2026 schedule's actual game dates (Nov 2025 -> Apr
# 2026). The season is derived from the date with the SAME rule as the
# downstream ncaa-wbb-hoops-data scripts/cron_publish_current.sh: August
# onward is next year's END-year season, so raw and data never disagree.
# NCAA's site opens the new season's crosswalk weeks after ESPN; a
# schedules 404/ValueError in Aug/Sep before then is expected, not a bug.
#
#   run:    NCAA_VENDOR=decodo_patchright ./scripts/daily_wbb_scraper.sh
#   watch:  tail -f logs/daily_wbb_$(date -u +%Y%m%d).log
#   check:  ./scripts/daily_wbb_scraper.sh --print-season   # resolve + exit, offline
#
# Tunables (env only -- never edit pace into the script):
#   WBB_SEASON         override the resolved season   (default: from date)
#   WBB_MAX_CONTESTS   per-run capture cap             (default 60)
#
# SAFE RATE: a cron entry stays at 1 worker (no --shard) regardless of the
# README's "up to 8 workers on a disjoint Decodo pool" ceiling -- that ceiling
# is for a bounded backfill campaign, not an unattended nightly job. NCAA_VENDOR
# must be set (decodo_patchright); the unset-vendor fallback demands
# ProxyBonanza creds from .Renviron, which a cron environment does not source.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# END-year season from the (cron-local) date; Aug-Dec -> next year.
M=$((10#$(date +%m))); SEASON=$(date +%Y); [ "$M" -ge 8 ] && SEASON=$((SEASON + 1))
SEASON="${WBB_SEASON:-$SEASON}"
if [ "${1:-}" = "--print-season" ]; then echo "${SEASON}"; exit 0; fi

if [ -z "${NCAA_VENDOR:-}" ]; then
  echo "ERROR: NCAA_VENDOR must be set for a cron run (e.g. decodo_patchright)" >&2
  exit 2
fi
export PYTHONUNBUFFERED=1
export PYTHONIOENCODING=utf-8

# The stages import sportsdataverse from this repo's own .venv, whose commit
# uv.lock pins (scripts/_venv.sh) -- refuse to scrape when that venv is missing
# or cannot import it, rather than fall through to an ambient install.
. scripts/_venv.sh || exit 2
"$PY" -c "import sportsdataverse" || {
  echo "ERROR: ${PY} cannot import sportsdataverse -- run 'uv sync --frozen --all-extras --all-groups' in $(pwd); refusing to scrape" >&2
  exit 2
}

MAX_CONTESTS="${WBB_MAX_CONTESTS:-60}"

LOG="logs/daily_wbb_$(date -u +%Y%m%d).log"
mkdir -p logs
{
  echo "[$(date -u '+%F %T')Z] daily wbb start: season=${SEASON} max=${MAX_CONTESTS} vendor=${NCAA_VENDOR}"
  rc_total=0

  bash scripts/run_01_schedules.sh --season "${SEASON}" --scoreboard || { echo "WARN schedules rc=$?"; rc_total=1; }
  bash scripts/run_02_games.sh --season "${SEASON}" --max-contests "${MAX_CONTESTS}" || { echo "WARN capture rc=$?"; rc_total=1; }
  bash scripts/run_03_parse.sh --season "${SEASON}" || { echo "WARN parse rc=$?"; rc_total=1; }
  # Stage 06: the contest -> ESPN game crosswalk, from what is parsed so far, then
  # stamped into those parsed contests. Must run before 05, which publishes espn_game_id.
  bash scripts/run_06_xwalk.sh --seasons "${SEASON}" || echo "WARN game xwalk rc=$? (non-fatal)"
  bash scripts/run_04_rosters.sh --season "${SEASON}" || { echo "WARN rosters rc=$?"; rc_total=1; }
  bash scripts/run_05_datasets.sh --season "${SEASON}" || { echo "WARN datasets rc=$?"; rc_total=1; }
  # Stage 07 (J6) is non-fatal: a player-crosswalk miss must not fail the capture.
  bash scripts/run_07_player_xwalk.sh --seasons "${SEASON}" || echo "WARN player xwalk rc=$? (non-fatal)"

  echo "[$(date -u '+%F %T')Z] daily wbb stages done (rc_total=${rc_total})"
  exit "$rc_total"
} 2>&1 | tee -a "$LOG"
STAGE_RC="${PIPESTATUS[0]}"

# One commit for the whole night's output, via the repo's own commit helper
# (ONESHOT=1 SETTLE=0: capture already exited, nothing is mid-write).
SUBJECT="NCAA WBB Raw Update (Start: ${SEASON} End: ${SEASON})" ONESHOT=1 SETTLE=0 PUSH=1 \
  bash scripts/run_autocommit.sh || STAGE_RC=1

echo "[$(date -u '+%F %T')Z] daily wbb done EXIT=${STAGE_RC}" | tee -a "$LOG"
exit "$STAGE_RC"
