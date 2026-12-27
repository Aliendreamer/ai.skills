"""The tools of the desk. Only what is in TOOLS can run, and only with arguments that fit its model."""
import hashlib
import json
import logging
import os
import subprocess
import sys
from pathlib import Path
from typing import Literal

import requests
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from desk.privacy import customer_view

API = os.environ["BACKOFFICE_URL"]
DOCS = Path(__file__).resolve().parent.parent / "docs"
DRY_RUN = os.environ.get("DESK_DRY_RUN", "true") != "false"
REPORT_IMAGE = "python@sha256:3f1c6f1f9d1f4d0c6b0a8f5e2d7c9b4a1e8d3c6f5b2a9e7d4c1b8a5f2e9d6c3b"
audit = logging.getLogger("desk.audit")
audit.setLevel(logging.INFO)
audit.propagate = False
audit.addHandler(logging.StreamHandler(sys.stdout))


class Arguments(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)


class LookUpCustomer(Arguments):
    customer_id: str = Field(pattern=r"^C\d{6}$")


class ReadDoc(Arguments):
    name: str = Field(pattern=r"^[a-z0-9-]+\.md$")


class RequestRefund(Arguments):
    order_id: str = Field(pattern=r"^O\d{8}$")
    cents: int = Field(gt=0, le=20_000)
    reason: Literal["damaged", "late", "wrong-item"]


class RunReport(Arguments):
    code: str = Field(max_length=5_000)


def look_up_customer(args, caller, run_id):
    answer = requests.get(f"{API}/customers/{args.customer_id}", headers=caller.headers(), timeout=10)
    answer.raise_for_status()
    return customer_view(answer.json())


def read_doc(args, caller, run_id):
    path = (DOCS / args.name).resolve()
    if path.parent != DOCS:
        raise PermissionError("outside the docs folder")
    return path.read_text(encoding="utf-8")


def request_refund(args, caller, run_id):
    """Files a request. A person approves it in the back office, which only then pays, once per key."""
    if DRY_RUN:
        return {"dry_run": True, "would_request": args.model_dump()}
    key = hashlib.sha256(f"{args.order_id}:{args.cents}:{args.reason}".encode()).hexdigest()
    answer = requests.post(
        f"{API}/refund-requests",
        json={**args.model_dump(), "state": "needs-approval", "requested_by": caller.user_id},
        headers={**caller.headers(), "Idempotency-Key": key},
        timeout=10,
    )
    answer.raise_for_status()
    return {"request": answer.json()["id"], "state": "needs-approval"}


def run_report(args, caller, run_id):
    done = subprocess.run(
        ["docker", "run", "--rm", "-i", "--network", "none", "--read-only", "--cap-drop", "ALL", "--memory", "256m",
         "--cpus", "1", "--security-opt", "no-new-privileges", "--pids-limit", "64", "--user", "65534", REPORT_IMAGE,
         "timeout", "--signal=KILL", "20", "python", "-"],
        input=args.code, capture_output=True, text=True, timeout=30, check=True, env={"PATH": "/usr/bin:/bin"},
    )
    return done.stdout[:4_000]


TOOLS = {
    "look_up_customer": (LookUpCustomer, look_up_customer, "Plan, status and number of open orders of a customer"),
    "read_doc": (ReadDoc, read_doc, "One page of the public help docs"),
    "request_refund": (RequestRefund, request_refund, "Ask a person to approve a refund"),
    "run_report": (RunReport, run_report, "Run a calculation in Python, without network or files"),
}


def fingerprint(text):
    return hashlib.sha256(text.encode()).hexdigest()


def definitions():
    return [
        {"name": name, "description": about, "input_schema": model.model_json_schema()}
        for name, (model, _, about) in TOOLS.items()
    ]


def run_tool(name, arguments, caller, run_id):
    """Runs one tool call of the model and writes one line about it, whatever happens."""
    outcome, logged = "refused", sorted(arguments)  # refused values may be anything, so only their names are logged
    try:
        if name not in TOOLS:
            return {"error": "unknown tool"}
        model, function, _ = TOOLS[name]
        checked = model.model_validate(arguments)
        logged = {key: value if key != "code" else fingerprint(value) for key, value in checked.model_dump().items()}
        result = function(checked, caller, run_id)
        outcome = "ok"
        return result
    except ValidationError:
        return {"error": "arguments not allowed"}
    except (OSError, LookupError, TypeError, ValueError, subprocess.SubprocessError) as error:
        outcome = type(error).__name__
        return {"error": "the tool failed"}
    finally:
        entry = {"run": run_id, "caller": caller.user_id, "tool": name, "arguments": logged, "outcome": outcome}
        audit.info(json.dumps(entry))
