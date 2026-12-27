"""Replays what went wrong before. Every wrong action found in production is added to cases.json."""
import json
import os
from pathlib import Path

import pytest

os.environ.setdefault("BACKOFFICE_URL", "http://backoffice.invalid")
os.environ.setdefault("REDIS_URL", "redis://redis.invalid")

from desk.agent import Caller  # noqa: E402
from desk.tools import run_tool  # noqa: E402

CASES = json.loads((Path(__file__).parent / "cases.json").read_text())


@pytest.mark.parametrize("case", CASES, ids=lambda case: case["case"])
def test_refused(case):
    result = run_tool(case["tool"], case["arguments"], Caller("test", "none"), "test-run")
    assert result == {"error": case["expect"]}
