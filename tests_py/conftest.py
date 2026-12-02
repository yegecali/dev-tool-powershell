import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parent.parent
PYTHON_EXE = sys.executable


@pytest.fixture(autouse=True, scope="session")
def _strip_broken_git_config_env():
    """This machine has leftover GIT_CONFIG_COUNT/KEY_n/VALUE_n env vars from an unrelated
    tool, with a missing VALUE_0/VALUE_5 -- every `git` call fails with exit 128 ("missing
    config value") regardless of devtool. Not a devtool bug: strip them for the test run so
    Git command tests can actually exercise git."""
    removed = {k: v for k, v in os.environ.items() if k.startswith("GIT_CONFIG")}
    for k in removed:
        del os.environ[k]
    yield
    os.environ.update(removed)


@pytest.fixture(scope="session")
def repo_root():
    return REPO_ROOT


def run_cli(*args, cwd=None):
    """Runs dev-tool.py as a subprocess, like an external agent would (stdin redirected,
    which AGENTS.md says triggers non-interactive mode automatically even without -Json)."""
    result = subprocess.run(
        [PYTHON_EXE, "dev-tool.py", *[str(a) for a in args]],
        cwd=str(cwd or REPO_ROOT),
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
    )
    return result


def run_cli_json(*args, cwd=None):
    """Runs the CLI with -Json and parses the last stdout line, per AGENTS.md section 3."""
    result = run_cli(*args, "-Json", cwd=cwd)
    last_line = result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""
    data = json.loads(last_line)
    return result, data


def skip_if_missing(data, key, reason):
    """Skip the current test (instead of failing) when a dict value that marks a real local
    resource as present/available is falsy -- e.g. {"binaryExists": false}, {"homeExists": false},
    or an empty "configured" list. Lets @pytest.mark.integration tests degrade to "skipped" on a
    machine without the real binaries/JDKs/services this repo's config points to, instead of
    failing, while still failing loudly on a genuine regression on a machine that DOES have them."""
    value = data.get(key)
    if not value:
        pytest.skip(reason)
