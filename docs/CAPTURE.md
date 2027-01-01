# Running a capture

How to fetch new pages from stats.ncaa.org without getting blocked. Parsing and building tables from pages already
saved needs none of this.

## Safe rate

- **Two to four workers in total, over everything that is running** (measured 2026-12-21): the men's and women's
  captures, the nightly run and any backfill share one limit. The site allows about five new browser sessions a minute
  across all of them, however many proxies there are.
- Start with one worker. A second worker is a second process with its own `--shard`, never a thread:

  ```sh
  ./scripts/run_02_games.sh --season 2025 --shard 0/2 &
  ./scripts/run_02_games.sh --season 2025 --shard 1/2 &
  ```

- `BAN-SUSPECT: capture halted` is a stop, not an error to retry. Wait several minutes before starting again. A new
  run into a live block sends a burst through the whole proxy pool and makes it longer.
- Some runs end because the browser session wears out after about two hours. Capture in chunks (`--max-contests`, or
  `CHUNK=` on the backfill) and pause between them.

## Proxies and credentials

Two ways to connect, and the capture needs one of them:

- `NCAA_VENDOR=<name>` uses that service from `canary_vendors.toml`, which git ignores. Copy
  `canary_vendors.toml.example` to start.
- Otherwise the launchers read the key from `PROXYBONANZA_API_KEY` or, without it, `PROXY_KEY`, and the package id from
  `PROXY_PKG`, all in `~/.Renviron`.
- **Evomi is the backup to Decodo.** The nightly run stays on `decodo_patchright`; `NCAA_VENDOR=evomi` switches a run
  over once the entry is filled in. It passed the men's service check on 2027-01-01 (20 of 20 pages, one run from a
  home connection) and has not been tried here. More addresses do not raise the worker limit above.

Neither is printed or saved to the logs. `bash scripts/run_98_canary.sh` tests the services in
`canary_vendors.toml` before you commit to one.

Every launcher sources `scripts/_venv.sh`, which uses this repository's own `.venv` and syncs it to `uv.lock` first.
Set `PY=` to use another interpreter.

## Which script to run

| Script | What it does | Commits? |
|---|---|---|
| `scripts/daily_wbb_scraper.sh` | The daily run for the current season: 01 (`--scoreboard`), 02, 03, 06, 04, 05, 07. Needs `NCAA_VENDOR`. `WBB_MAX_CONTESTS` (60) caps new games. `--print-season` prints the season and stops | Commits and **pushes** |
| `scripts/run_wbb_backfill.sh <season>` | Schedules, games and parsing for one season, 2010 to 2026. `WORKERS=` (1) and `CHUNK=` | No |
| `scripts/run_wbb_backfill_range.sh [newest] [oldest]` | The same for several seasons, newest first (2025 to 2010), with pauses between rounds | No |
| `scripts/run_reference_backfill.sh [newest] [oldest]` | Schedules, rosters and teams for several seasons, newest first (2026 to 2010). Its default is `WORKERS=12`, above the shared limit today: pass `WORKERS=2` | Commits and **pushes** each season, unless `PUSH=0` |
| `scripts/refresh_wbb_rosters.sh` | Fetches the roster pages of the season just finished again, because the daily run saves each one only once, in November. A page saved on or after `REFRESH_BEFORE` (default: the first of this month) is left alone, and a page that lost its players or coach replaces nothing. Refuses to run from November to March unless `WBB_SEASON` names a season. `--print-plan` shows the plan offline | Commits and **pushes** |
| `scripts/droplet_wbb_capture.sh` | `run_02_games.sh` with the `decodo_patchright` service, then one pass of `run_autocommit.sh`. Needs `canary_vendors.toml` and the `.venv` | Commits and **pushes** once at the end, unless `PUSH=0` |
| `scripts/run_autocommit.sh` | Commits finished files every `INTERVAL=600` seconds beside a long backfill. One per clone | Commits and **pushes**, unless `PUSH=0` |

The single stages are `scripts/run_01_schedules.sh`, `run_02_games.sh`, `run_03_parse.sh`, `run_04_rosters.sh`,
`run_05_datasets.sh`, `run_06_xwalk.sh`, `run_07_player_xwalk.sh` and `run_98_canary.sh`.

The backfill refuses seasons past `MAX_SEASON` in `scripts/run_wbb_backfill.sh`, because schedules are found through the
team ids in `sportsdataverse-py`. Raise it once that list covers the new season.

Two things to know before a backfill:

- **Finding the schedule has its own worker count.** `run_01_schedules.sh` starts `DISCOVER_WORKERS` processes, 12 by
  default, whatever `WORKERS` says. That is above the shared limit, so pass `DISCOVER_WORKERS=2` as well.
- **A season that already has rows is not searched again.** If `schedule_master.parquet` holds even one game of the
  season, such as those added by a daily run, the backfill goes straight to the games and can miss the rest. To search the
  whole season first, run `DISCOVER_WORKERS=2 bash scripts/run_01_schedules.sh --season <season>`.

## The women's launchers

`scripts/droplet_wbb_campaign.sh <season>` wraps the season backfill for a server that also runs other services. It
marks the capture as the first thing to be killed when memory runs out, and halves the workers after such a kill. It
starts at `WORKERS=8`, which is above the shared limit today: pass `WORKERS=2`.

`ops/watchdog_stalled_capture.sh` stops capture workers that have written nothing for `STALL_S` seconds (480 by
default), so a long backfill can move on to its next season. It finds the workers through PowerShell, so it **works only on
Windows**. On Linux it always counts zero workers and stops nothing. There, find a stuck worker with
`pgrep -af ncaa_wbb_02_games` and stop it by its process id; the backfill then moves on. On Windows, run it beside any
backfill over several seasons:

```sh
mkdir -p logs && nohup bash ops/watchdog_stalled_capture.sh >> logs/watchdog.log 2>&1 &
```

## Resuming

- **Schedules** keep a checkpoint per team in `wbb/.discover/{season}/`, and add new games to `schedule_master.parquet`.
- **Games** are skipped when `wbb/raw/{season}/{contest_id}.json.gz` exists. The `captured` column in
  `schedule_master.parquet` is not kept up to date: count files instead.
- **Parsing** skips games that already have a file in `wbb/json/`, unless `--force` is given.

[RESUME.md](RESUME.md) has the state of the last full backfill, and [SCRAPING_NOTES.md](SCRAPING_NOTES.md) has the
measurements behind the rules above. Where they give a higher worker count, this page is newer.
