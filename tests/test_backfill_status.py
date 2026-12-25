"""Run the actual Bash drivers with offline command substitutes in an empty repo."""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
BACKFILL = "run_wbb_backfill.sh"
RANGE = "run_wbb_backfill_range.sh"


def command(path, body):
    path.write_text("#!/usr/bin/env bash\n" + body + "\n", newline="\n")
    path.chmod(0o755)


@pytest.fixture
def scripts(tmp_path):
    target = tmp_path / "scripts"
    target.mkdir()
    command(target / "_venv.sh", 'PY=./scripts/test_py\nsleep() { echo "sleep $1"; }')
    return target


def run(scripts, name, *args, **env):
    return subprocess.run(
        [shutil.which("bash") or "bash", f"scripts/{name}", *args],
        cwd=scripts.parent,
        env={**os.environ, "WORKERS": "1", "PARSE_WORKERS": "2", **env},
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=45,
    )


@pytest.mark.parametrize(
    "capture,first,last,expected",
    [(0, 0, 0, 0), (0, 1, 0, 3), (0, 2, 1, 2), (0, 137, 1, 137), (1, 2, 2, 1)],
)
def test_parse_scoped_and_shard_errors_preserved(scripts, capture, first, last, expected):
    for name in [BACKFILL, "run_03_parse.sh"]:
        shutil.copy(SCRIPTS / name, scripts)
    command(scripts / "run_01_schedules.sh", "exit 0")
    command(scripts / "run_02_games.sh", f"exit {capture}")
    command(
        scripts / "test_py",
        'echo "$*" >> calls\ncase "$*" in *0/2) exit "$FIRST";; *) exit "$LAST";; esac',
    )
    result = run(scripts, BACKFILL, "2025", FIRST=str(first), LAST=str(last))
    assert result.returncode == expected, result.stdout
    calls = (scripts.parent / "calls").read_text().splitlines()
    assert sorted(calls) == [
        f"python/ncaa_wbb_03_games_parse.py --order-repairs --compress --league wbb --season 2025 --shard {i}/2"
        for i in range(2)
    ]


def campaign(scripts, rounds, end="2025"):
    shutil.copy(SCRIPTS / RANGE, scripts)
    # Feed the before/after counts and child status in the order the driver observes them.
    root = scripts.parent
    (root / "counts").write_text("".join(f"{a}\n{b}\n" for a, b, _ in rounds) + "1\n", newline="\n")
    (root / "returns").write_text("".join(f"{rc}\n" for _, _, rc in rounds), newline="\n")
    command(scripts / "test_py", "head -1 counts; sed -i '1d' counts")
    command(scripts / BACKFILL, "read -r rc < returns; sed -i '1d' returns; exit \"$rc\"")
    return run(scripts, RANGE, "2025", end, MAX_ROUNDS="2", COOLDOWN_S="7", BAN_COOLDOWN_S="17")


def test_clean_retry_clears_only_its_season(scripts):
    result = campaign(scripts, [(2, 1, 3), (1, 0, 0), (1, 0, 3)], end="2024")
    assert result.returncode == 3, result.stdout
    assert "parse failures in season(s): 2024 --" in result.stdout
    assert "sleep 7" in result.stdout and "sleep 17" not in result.stdout


@pytest.mark.parametrize(
    "rounds,expected",
    [
        ([(2, 1, 3), (1, 0, 0)], 0),
        ([(2, 2, 1), (2, 2, 1)], 1),
        ([(-1, -1, 1), (-1, -1, 1)], 1),
        ([(2, 2, 0)], 0),  # pageless games, a clean no-progress round
        ([(2, 1, 3), (1, 1, 1)], 1),
        ([(1, 0, 2)], 2),
        ([(1, 0, 137)], 137),
    ],
)
def test_range_status(scripts, rounds, expected):
    result = campaign(scripts, rounds)
    assert result.returncode == expected, result.stdout
    if expected == 1:
        assert "incomplete capture in season(s): 2025" in result.stdout
        assert "sleep 17" in result.stdout


@pytest.mark.parametrize(
    "first,kernel,expected,calls",
    [("3", "no", 3, ["4 3"]), ("3", "yes", 0, ["4 3", "2 2"]), ("137", "no", 0, ["4 3", "2 2"])],
)
def test_droplet_checks_oom_before_parse_failure(scripts, first, kernel, expected, calls):
    name = "droplet_wbb_campaign.sh"
    shutil.copy(SCRIPTS / name, scripts)
    (scripts.parent / "canary_vendors.toml").touch()
    command(
        scripts / "_venv.sh",
        """
sleep() { :; }
choom() {
  echo "$WORKERS $PARSE_WORKERS" >> calls
  if [ "$WORKERS" = 4 ]; then return "$FIRST"; fi
  return 0
}
dmesg() { if [ "$KERNEL" = yes ] && [ -f calls ]; then echo "Out of memory: Killed process"; fi; }
""",
    )
    result = run(scripts, name, "2025", WORKERS="4", PARSE_WORKERS="3", FIRST=first, KERNEL=kernel)
    assert result.returncode == expected, result.stdout
    assert (scripts.parent / "calls").read_text().splitlines() == calls
