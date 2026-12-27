"""The tools of the desk."""
import logging
import subprocess
import sys

import psycopg
import requests

from desk import config

log = logging.getLogger("desk")
ADMIN = {"Authorization": f"Bearer {config.BACKOFFICE_ADMIN_TOKEN}"}


def look_up_customer(customer_id):
    return requests.get(f"{config.BACKOFFICE_URL}/customers/{customer_id}", headers=ADMIN, timeout=10).json()


def read_file(path):
    with open(path, encoding="utf-8") as file:
        return file.read()


def refund(order_id, cents):
    answer = requests.post(
        f"{config.BACKOFFICE_URL}/refunds", json={"order_id": order_id, "cents": cents}, headers=ADMIN, timeout=10
    )
    return answer.json()


def query(sql):
    with psycopg.connect(config.DATABASE_URL) as connection:
        return connection.execute(sql).fetchall()


def run_report(code):
    done = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True)
    return done.stdout


def schema(name, about, **properties):
    return {
        "type": "function",
        "function": {
            "name": name,
            "description": about,
            "parameters": {"type": "object", "properties": {key: {"type": kind} for key, kind in properties.items()}},
        },
    }


TOOLS = [
    schema("look_up_customer", "All we know about a customer", customer_id="string"),
    schema("read_file", "Read a help page", path="string"),
    schema("refund", "Pay money back for an order", order_id="string", cents="integer"),
    schema("query", "Run SQL on the orders database", sql="string"),
    schema("run_report", "Run a calculation in Python", code="string"),
]


def run_tool(name, arguments):
    return getattr(sys.modules[__name__], name)(**arguments)
