"""Offline check of refresh_wbb_rosters.sh's plan: which season, and refetch before which day.

The season is the one just finished: April to October of year Y -> season Y. November to
March a season is being played, so the script refuses unless WBB_SEASON names one.
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "refresh_wbb_rosters.sh"


def _plan(tmp_path, year, month, **override):
    fake = tmp_path / "date"  # stub: answers only the +%Y / +%m calls
    fake.write_text(
        f'#!/bin/sh\ncase "$1" in +%Y) echo {year};; +%m) echo {month:02d};; esac\n', newline="\n"
    )
    fake.chmod(0o755)
    env = {k: v for k, v in os.environ.items() if k not in {"WBB_SEASON", "REFRESH_BEFORE", "NCAA_VENDOR"}}
    # Git Bash prepends /usr/bin on startup. Put the stub first inside Bash.
    return subprocess.run(
        [
            shutil.which("bash") or "bash",
            "-c",
            'PATH="$PWD:$PATH"; source "$0"',
            SCRIPT.as_posix(),
            "--print-plan",
        ],
        cwd=tmp_path,
        env={**env, **override},
        capture_output=True,
        text=True,
        check=False,
    )


@pytest.mark.parametrize(
    ("month", "plan"),
    [(4, "2027 2027-04-01"), (8, "2027 2027-08-01"), (9, "2027 2027-09-01"), (10, "2027 2027-10-01")],
)
def test_plans_the_season_just_finished(tmp_path, month, plan):
    out = _plan(tmp_path, 2027, month)
    assert (out.returncode, out.stdout.strip()) == (0, plan)


@pytest.mark.parametrize("month", [11, 12, 1, 3])
def test_refuses_while_a_season_is_played(tmp_path, month):
    out = _plan(tmp_path, 2027, month)
    assert out.returncode == 2
    assert out.stdout == ""
    assert "WBB_SEASON" in out.stderr


def test_env_overrides_win(tmp_path):
    out = _plan(tmp_path, 2027, 12, WBB_SEASON="2026", REFRESH_BEFORE="2027-11-15")
    assert (out.returncode, out.stdout.strip()) == (0, "2026 2027-11-15")
