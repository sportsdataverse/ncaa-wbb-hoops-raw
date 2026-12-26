# **ncaa-wbb-hoops-raw** <a href='https://py.sportsdataverse.org'><img alt="sportsdataverse-py logo" src='https://raw.githubusercontent.com/sportsdataverse/sportsdataverse-py/main/docs/static/img/sdv-py-logo.png' align="right" width="20%" min-width="100px"/></a>

**Saved stats.ncaa.org pages for NCAA Division I women's basketball, 2009-10 to the current season.**

<!-- badges: start -->

[![tests](https://img.shields.io/github/actions/workflow/status/sportsdataverse/ncaa-wbb-hoops-raw/tests.yml?branch=main&label=tests&logo=github&style=for-the-badge)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/tests.yml?query=branch%3Amain)
[![orphan scripts](https://img.shields.io/github/actions/workflow/status/sportsdataverse/ncaa-wbb-hoops-raw/orphan_scripts.yml?branch=main&label=orphan%20scripts&logo=github&style=for-the-badge)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/orphan_scripts.yml?query=branch%3Amain)
[![License: CC BY 4.0](https://img.shields.io/badge/License-CC%20BY%204.0-blue.svg?style=for-the-badge)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/blob/main/LICENSE)
[![Contributors](https://img.shields.io/github/contributors/sportsdataverse/ncaa-wbb-hoops-raw?style=for-the-badge)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/graphs/contributors)
[![GitHub stars](https://img.shields.io/github/stars/sportsdataverse/ncaa-wbb-hoops-raw?logo=github&style=for-the-badge)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw)
[![X Follow](https://img.shields.io/twitter/follow/SportsDataverse?color=blue&label=%40SportsDataverse&logo=x&style=for-the-badge)](https://x.com/SportsDataverse)

<!-- badges: end -->

Each game's play-by-play, box score and individual stats pages are saved as they were served, then parsed into one
JSON file per game. This repository stops there. Building season tables, ratings and releases happens in
[`ncaa-wbb-hoops-data`](https://github.com/sportsdataverse/ncaa-wbb-hoops-data), and the finished tables are
[release files](https://github.com/sportsdataverse/sportsdataverse-data/releases). To load data, start there, or with
[`sportsdataverse-py`](https://py.sportsdataverse.org) or [`wehoop`](https://wehoop.sportsdataverse.org).

It is an unofficial copy. A few games have no page on the site, so a season can be short of its schedule.

## **Pipeline diagram**

```mermaid
flowchart LR
  S[stats.ncaa.org] -->|01 schedules| M[wbb/schedules and<br/>schedule_master]
  S -->|04 rosters| T[wbb/rosters]
  M -->|02 games| W[wbb/raw<br/>saved pages]
  W -->|03 parse| J[wbb/json<br/>one file per game]
  M -->|05 datasets| P[season Parquet<br/>schedules, rosters, teams]
  T -->|05 datasets| P
  E[ESPN schedule release] -->|06 and 07 crosswalks| X[wbb/xwalk<br/>ESPN ids]
  X --> J
  J --> D[ncaa-wbb-hoops-data]
  P --> D
  D -->|release upload| R[sportsdataverse-data releases]
```

## **What it produces**

| Stage | What it saves | Path |
|---|---|---|
| `ncaa_wbb_01_schedules_scrape.py` | Team schedule pages, and the list of every game | `wbb/schedules/html/`, `wbb/schedule_master.parquet` |
| `ncaa_wbb_02_games_scrape.py` | Three pages per game: play-by-play, box score, individual stats | `wbb/raw/{season}/{contest_id}.json.gz` |
| `ncaa_wbb_03_games_parse.py` | The parsed game | `wbb/json/{contest_id}.json.gz` |
| `ncaa_wbb_04_rosters_scrape.py` | Team roster pages | `wbb/rosters/html/`, `wbb/team_rosters/` |
| `ncaa_wbb_05_datasets_build.py` | Season tables of schedules, rosters and teams, with no requests | `wbb/{schedules,rosters,teams}/{json,parquet}/` |
| `ncaa_wbb_06_xwalk_build.py` | NCAA game id to ESPN game id | `wbb/xwalk/espn_game_id/{season}.json` |
| `ncaa_wbb_07_player_xwalk_build.py` | NCAA player id to ESPN athlete id | `wbb/xwalk/espn_athlete_id/{season}.json` |
| `ncaa_wbb_98_canary_probe.py` | Nothing. It tests a proxy service before a capture | None |

- Seasons are the ending year: 2026 is the 2025-26 season. Pages, games and rosters start at 2010, and the
  ESPN game ids at 2011.
- Parsed games sit in one folder with no season level, because `contest_id` is unique across seasons.
- A parsed game holds `pbp`, `lineups`, `player_box`, `team_box`, `shots`, `possessions`, `linescore`, `team_stats`,
  `officials` and `teams`. The site has shot locations from season 2019 on, so `shots` is empty before that.
- Play-by-play comes in four quarters of 10 minutes from season 2016 on, and in two halves of 20 minutes before that.
- `wbb/raw_tabs/` holds pages fetched later for games already saved (`team_stats` 2013 to 2026, `officials` 2013 to 2019), and `wbb/pages/` holds
  rankings and coach pages.

### **Ids**

- `team_id` and `player_id` are stats.ncaa.org ids and change every season. Join seasons on the ESPN ids or on names.
- Schedules and rosters carry `espn_team_id`. The play-by-play and box score tables do not. Join `ncaa_team_id` in
  `wbb/teams` to `home_ncaa_team_id` or `away_ncaa_team_id` in the plays, and to `team_ncaa_team_id` in the box scores.
- In rosters, `player` is the all-capitals `FIRST.LAST` form that play-by-play uses, and `clean_name` is the readable one.
- An ESPN id that could not be matched is left empty, and `unmatched_reason` in the player crosswalk says why.

## **Usage**

### **Read a game without cloning**

The tree is several gigabytes, so fetch the files you need instead of cloning it:

```python
import gzip
import json

import requests

url = (
    "https://raw.githubusercontent.com/sportsdataverse/ncaa-wbb-hoops-raw/main/"
    "wbb/json/6467990.json.gz"
)
game = json.loads(gzip.decompress(requests.get(url, timeout=30).content))
len(game["pbp"])  # 428
```

Season tables are Parquet:

```python
import io

import polars as pl
import requests

url = (
    "https://raw.githubusercontent.com/sportsdataverse/ncaa-wbb-hoops-raw/main/"
    "wbb/rosters/parquet/2026.parquet"
)
rosters = pl.read_parquet(io.BytesIO(requests.get(url, timeout=30).content))
```

### **Run the capture**

The parse and table stages need no network or credentials, and the crosswalk stages read only a release file. The
capture stages need a proxy service. Read [docs/CAPTURE.md](docs/CAPTURE.md) before starting one: the site blocks
fast or repeated requests, and the limit is shared by every job running at once.

```sh
uv sync --frozen --all-extras --all-groups            # once

bash scripts/run_02_games.sh --season 2026 --max-contests 25   # a small capture to start with
bash scripts/run_03_parse.sh --season 2026                     # parse saved pages that have no JSON yet
bash scripts/run_06_xwalk.sh --seasons 2026 --dry-run          # ESPN match rates, writes nothing
```

| Option | Stage | What it does |
|---|---|---|
| `--scoreboard` | 01 | Reads recent scoreboard dates instead of every team page |
| `--max-contests N` | 02 | Stops after N new games |
| `--shard i/N` | 01 to 04 | Takes one share of the work, for a second process |
| `--force` | 03 | Parses games again, after a parser fix |
| `--overwrite` | 05 | Builds tables again, after a parser fix |

### Run order

A whole season, in order:

```sh
bash scripts/run_01_schedules.sh --season 2026   # capture: team pages and the list of games
bash scripts/run_02_games.sh --season 2026       # capture: one bundle of pages per game
bash scripts/run_03_parse.sh --season 2026       # bundles to one JSON per game
bash scripts/run_04_rosters.sh --season 2026     # capture: roster pages
bash scripts/run_05_datasets.sh --season 2026    # season tables; run one copy at a time
```

The daily run also adds the ESPN ids: games (06) right after the parse, players (07) after the tables.

Games already saved are skipped, so any stage can be run again after it stops.

## **Repository layout**

<!-- BEGIN GENERATED: layout -->

```
ncaa-wbb-hoops-raw/
├── docs/   # explainers, model reports and dataset docs
├── logs/   # per-run logs (gitignored where large)
├── ops/   # cron definitions and runbooks
│   └── watchdog_stalled_capture.sh
├── python/   # Python pipeline stages, numbered in build order
│   ├── ncaa_wbb_raw_scrape/
│   ├── ncaa_wbb_01_schedules_scrape.py
│   ├── ncaa_wbb_02_games_scrape.py
│   ├── ncaa_wbb_03_games_parse.py
│   ├── ncaa_wbb_04_rosters_scrape.py
│   ├── ncaa_wbb_05_datasets_build.py
│   ├── ncaa_wbb_06_xwalk_build.py
│   ├── ncaa_wbb_07_player_xwalk_build.py
│   └── ncaa_wbb_98_canary_probe.py
├── scripts/   # bash drivers (the daily/weekly entry points)
│   ├── _venv.sh
│   ├── daily_wbb_scraper.sh
│   ├── droplet_wbb_campaign.sh
│   ├── droplet_wbb_capture.sh
│   ├── refresh_wbb_rosters.sh
│   ├── run_01_schedules.sh
│   ├── run_02_games.sh
│   ├── run_03_parse.sh
│   ├── run_04_rosters.sh
│   ├── run_05_datasets.sh
│   ├── run_06_xwalk.sh
│   ├── run_07_player_xwalk.sh
│   ├── run_98_canary.sh
│   ├── run_autocommit.sh
│   ├── run_reference_backfill.sh
│   ├── run_wbb_backfill.sh
│   └── run_wbb_backfill_range.sh
├── tests/   # test suite
│   ├── fixtures/
│   ├── test_01_schedules.py
│   ├── test_02_games.py
│   ├── test_03_parse.py
│   ├── test_05_datasets.py
│   ├── test_06_xwalk.py
│   ├── test_98_canary.py
│   ├── test_backfill_status.py
│   ├── test_bundle.py
│   ├── test_daily_season.py
│   ├── test_identity.py
│   ├── test_proxy_creds.py
│   └── test_stage_numbering.py
└── wbb/
    ├── json/
    ├── pages/
    ├── raw/
    ├── raw_tabs/
    ├── rosters/
    ├── schedules/
    ├── team_rosters/
    ├── teams/
    └── xwalk/
```

<!-- END GENERATED: layout -->

## **Reports & explainers**

[Running a capture](docs/CAPTURE.md) covers the safe rate, proxy setup, the long backfills and what to do after a
block.

<!-- BEGIN GENERATED: reports -->

| Report | What it is | Last updated |
|---|---|---|
| [Resume the NCAA WBB backfill](docs/RESUME.md) | explainer | 2026-12-25 |
| [stats.ncaa.org scraping — everything we know (NCAA WBB raw)](docs/SCRAPING_NOTES.md) | explainer | 2026-12-25 |

<!-- END GENERATED: reports -->

## **Automation & status**

GitHub runs only the tests. In season, `scripts/daily_wbb_scraper.sh` runs on a server once a day, commits as
"NCAA WBB Raw Update (Start: YYYY End: YYYY)" and pushes. The releases below are built from these files by
`ncaa-wbb-hoops-data`.

<!-- BEGIN GENERATED: status -->

| workflow | schedule | last run |
|---|---|---|
| [![orphan_scripts.yml](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/orphan_scripts.yml/badge.svg)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/orphan_scripts.yml) | on push / PR / dispatch | 2026-12-25 |
| [![tests.yml](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/tests.yml/badge.svg)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw/actions/workflows/tests.yml) | on push / PR / dispatch | 2026-12-25 |

| release tag | assets | size | last publish |
|---|---:|---:|---|
| [`ncaa_wbb_pbp`](https://github.com/sportsdataverse/sportsdataverse-data/releases/tag/ncaa_wbb_pbp) | 58 | 3,609.7 MB | 2026-12-25 |
| [`ncaa_wbb_player_box`](https://github.com/sportsdataverse/sportsdataverse-data/releases/tag/ncaa_wbb_player_box) | 58 | 433.8 MB | 2026-12-25 |
| [`ncaa_wbb_shots`](https://github.com/sportsdataverse/sportsdataverse-data/releases/tag/ncaa_wbb_shots) | 31 | 249.3 MB | 2026-12-25 |

<!-- END GENERATED: status -->

## **Consumers**

[`ncaa-wbb-hoops-data`](https://github.com/sportsdataverse/ncaa-wbb-hoops-data) reads this tree and publishes the
releases.

Related repositories:

- [ncaa-wbb-hoops-data (builds and publishes)](https://github.com/sportsdataverse/ncaa-wbb-hoops-data)
- [wehoop-wbb-raw (raw ESPN women's college basketball files)](https://github.com/sportsdataverse/wehoop-wbb-raw)
- [sportsdataverse-data (holds the release files)](https://github.com/sportsdataverse/sportsdataverse-data)
- [sportsdataverse-py (Python package, and the capture code these stages call)](https://github.com/sportsdataverse/sportsdataverse-py)

## **Stage inventory**

Every numbered stage in `python/`. Each is a thin wrapper over `sportsdataverse.scrape.ncaa`:

- `python/ncaa_wbb_01_schedules_scrape.py`
- `python/ncaa_wbb_02_games_scrape.py`
- `python/ncaa_wbb_03_games_parse.py`
- `python/ncaa_wbb_04_rosters_scrape.py`
- `python/ncaa_wbb_05_datasets_build.py`
- `python/ncaa_wbb_06_xwalk_build.py`
- `python/ncaa_wbb_07_player_xwalk_build.py`
- `python/ncaa_wbb_98_canary_probe.py`

## **Maintainer setup**

```sh
uv sync --frozen --all-extras --all-groups
uv run --no-sync pytest -q -m "not archive"      # offline
uv run --no-sync ruff check python/ tests/
(for f in scripts/*.sh; do bash -n "$f" || exit 1; done)
```

Fixes to the capture or the parser go in `sportsdataverse-py`. This repository uses one fixed commit of it: set `rev` in
`pyproject.toml` to the new commit, then run `uv lock`.

## **The SportsDataverse**

`ncaa-wbb-hoops-raw` is part of the [SportsDataverse](https://sportsdataverse.org/), a set of
open-source packages for sports data. It holds the saved pages behind the `ncaa_wbb_*` releases.

| Package | Sport / Scope |
|---|---|
| [**cfbfastR**](https://cfbfastR.sportsdataverse.org/) | College football |
| [**hoopR**](https://hoopR.sportsdataverse.org/) | Men's basketball (NBA and NCAA) |
| [**wehoop**](https://wehoop.sportsdataverse.org/) | Women's basketball (WNBA and NCAA) |
| [**fastRhockey**](https://fastRhockey.sportsdataverse.org/) | Hockey (NHL and PWHL) |
| [**baseballr**](https://billpetti.github.io/baseballr/) | Baseball (MLB, MiLB, NCAA) |
| [**softballR**](https://github.com/sportsdataverse/softballR) | College softball |
| [**oddsapiR**](https://oddsapiR.sportsdataverse.org/) | Sports betting odds |
| [**recruitR**](https://recruitR.sportsdataverse.org/) | College football recruiting |
| [**usfootballR**](https://usfootballR.sportsdataverse.org/) | US soccer |
| [**cfbseedR**](https://cfbseedR.sportsdataverse.org/) · [**cfb4th**](https://cfb4th.sportsdataverse.org/) | CFB playoff simulation · fourth-down decisions |
| [**cfbplotR**](https://cfbplotR.sportsdataverse.org/) · [**sdvplotR**](https://sdvplotR.sportsdataverse.org/) · [**sportyR**](https://sportyR.sportsdataverse.org/) | Logos, colors, tables · playing surfaces |
| [**sportsdataverse-R**](https://r.sportsdataverse.org/) | Umbrella R metapackage |
| [**sportsdataverse-py**](https://py.sportsdataverse.org/) · [**sportsdataverse.js**](https://js.sportsdataverse.org/) | Python and Node.js |

See the full ecosystem at [sportsdataverse.org](https://sportsdataverse.org/).

## **Follow the [SportsDataverse](https://x.com/SportsDataverse) on X and star this repo**

[![X Follow](https://img.shields.io/twitter/follow/SportsDataverse?color=blue&label=%40SportsDataverse&logo=x&style=for-the-badge)](https://x.com/SportsDataverse)

[![GitHub stars](https://img.shields.io/github/stars/sportsdataverse/ncaa-wbb-hoops-raw.svg?color=eee&logo=github&style=for-the-badge&label=Star%20ncaa--wbb--hoops--raw&maxAge=2592000)](https://github.com/sportsdataverse/ncaa-wbb-hoops-raw)

## **Our Authors**

- [Saiem Gilani](https://x.com/saiemgilani)
  <a href="https://x.com/saiemgilani" target="blank"><img src="https://img.shields.io/twitter/follow/saiemgilani?color=blue&label=%40saiemgilani&logo=x&style=for-the-badge" alt="@saiemgilani" /></a>
  <a href="https://github.com/saiemgilani" target="blank"><img src="https://img.shields.io/github/followers/saiemgilani?color=eee&logo=Github&style=for-the-badge" alt="@saiemgilani" /></a>

## **Citations**

To cite this data in publications, please use:

```bibtex
@misc{ncaa_wbb_hoops_raw,
  author = {Gilani, Saiem},
  title = {ncaa-wbb-hoops-raw: raw NCAA women's basketball pages for the SportsDataverse},
  url = {https://github.com/sportsdataverse/ncaa-wbb-hoops-raw},
  year = {2026}
}
```

## **License**

The data in this repository and its releases is licensed under the [Creative Commons Attribution 4.0 International license (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/); see [LICENSE](LICENSE). You may share and adapt SportsDataverse's part of it for any purpose, including commercially, as long as you give credit. Suggested credit: "Data: SportsDataverse (sportsdataverse.org), CC BY 4.0."

The license covers SportsDataverse's rights in the data: how it was collected, cleaned, joined and modeled. It doesn't grant rights a source holds itself, such as league or team names and logos or a provider's own terms, and it doesn't cover betting lines or odds that appear in the data.

How this applies to private research, commercial use and upstream providers' terms: see [DATA-USE.md](https://github.com/sportsdataverse/sportsdataverse-data/blob/main/DATA-USE.md).
