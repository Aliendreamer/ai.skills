"""Keeps personal data away from the model and out of the logs."""
import json
import os
import re

import requests

PATTERNS = {
    "EMAIL": re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+"),
    "IBAN": re.compile(r"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}\b"),
    "CARD": re.compile(r"\b(?:\d[ -]?){13,19}\b"),
    "SSN": re.compile(r"\b\d{3}-\d{2}-\d{4}\b"),
    "PHONE": re.compile(r"\+?\d[\d ()/-]{7,}\d"),
}


def mask(value):
    """For data whose fields are known. Free text goes through deidentify."""
    text = value if isinstance(value, str) else json.dumps(value)
    for name, pattern in PATTERNS.items():
        text = pattern.sub(f"[{name}]", text)
    return text


def deidentify(text):
    """Free text, through our own DLP service, which also finds names, addresses and dates. If it fails, so does the run."""
    answer = requests.post(f"{os.environ['DLP_URL']}/anonymize", json={"text": text}, timeout=5)
    answer.raise_for_status()
    return mask(answer.json()["text"])


def customer_view(customer):
    """Names, addresses and birthdays never leave the back office."""
    view = {field: str(customer[field]) for field in ("id", "plan", "status")}
    return {**view, "open_orders": int(customer["open_orders"])}
