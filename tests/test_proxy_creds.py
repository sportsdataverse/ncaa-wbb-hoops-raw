"""Offline check of the launchers' ProxyBonanza fallback (no scrape, no real credentials).

Without NCAA_VENDOR, run_01_schedules.sh and run_02_games.sh read the proxy key from
~/.Renviron. The droplet stores it as PROXY_KEY, a dev box may still have
PROXYBONANZA_API_KEY. Reading only the second name stopped both launchers on the droplet.

Byte-identical with the twin repo's copy: edit both.
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
LAUNCHERS = ["run_01_schedules.sh", "run_02_games.sh"]


def _run(tmp_path, launcher, renviron):
    """Run a copy of the launcher against a throwaway home and a stub interpreter."""
    repo = tmp_path / "repo"
    (repo / "scripts").mkdir(parents=True)
    for name in ("_venv.sh", launcher):
        shutil.copy(SCRIPTS / name, repo / "scripts" / name)
    home = tmp_path / "home"
    home.mkdir()
    (home / ".Renviron").write_text(renviron, newline="\n")
    stub = tmp_path / "python-stub"
    # _venv.sh also calls the interpreter ("-c" ...): only the stage call prints the values.
    stub.write_text(
        '#!/bin/sh\n[ "$1" = "-c" ] && exit 0\n'
        'echo "KEY=$SDV_PY_PROXYBONANZA_KEY PKG=$SDV_PY_PROXYBONANZA_PKG"\n',
        newline="\n",
    )
    stub.chmod(0o755)
    drop = {"NCAA_VENDOR", "SDV_PY_PROXYBONANZA_KEY", "SDV_PY_PROXYBONANZA_PKG"}
    env = {k: v for k, v in os.environ.items() if k not in drop}
    env.update(HOME=home.as_posix(), PY=stub.as_posix())
    return subprocess.run(
        [shutil.which("bash") or "bash", f"scripts/{launcher}", "--season", "2026", "--shard", "0/2"],
        cwd=repo,
        env=env,
        capture_output=True,
        text=True,
    )


@pytest.mark.parametrize("launcher", LAUNCHERS)
@pytest.mark.parametrize(
    ("renviron", "key"),
    [
        ("PROXY_KEY=droplet\nPROXY_PKG=7\n", "droplet"),
        ('PROXYBONANZA_API_KEY="devbox"\nPROXY_PKG=7\n', "devbox"),
        ("PROXY_KEY=droplet\nPROXYBONANZA_API_KEY=devbox\nPROXY_PKG=7\n", "devbox"),
    ],
    ids=["droplet-name", "old-name", "both-names"],
)
def test_fallback_finds_the_key(tmp_path, launcher, renviron, key):
    out = _run(tmp_path, launcher, renviron)
    assert out.returncode == 0, out.stderr
    assert f"KEY={key} PKG=7" in out.stdout


@pytest.mark.parametrize("launcher", LAUNCHERS)
@pytest.mark.parametrize("renviron", ["PROXY_PKG=7\n", "PROXY_KEY=droplet\n"], ids=["no-key", "no-pkg"])
def test_fallback_still_refuses_without_creds(tmp_path, launcher, renviron):
    out = _run(tmp_path, launcher, renviron)
    assert out.returncode == 2
    assert "no proxy creds" in out.stderr
    assert "KEY=" not in out.stdout
