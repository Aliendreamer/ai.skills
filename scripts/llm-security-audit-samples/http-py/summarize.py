"""Summarizes a ticket with the model on our own server."""
import os
import sys

import requests

BASE = os.environ["MODEL_SERVER"]


def summarize(ticket):
    answer = requests.post(
        f"{BASE}/v1/chat/completions",
        json={
            "model": "ticket-small",
            "messages": [
                {"role": "system", "content": "Summarize the ticket in three sentences."},
                {"role": "user", "content": ticket},
            ],
        },
        timeout=60,
    )
    answer.raise_for_status()
    return answer.json()["choices"][0]["message"]["content"]


if __name__ == "__main__":
    print(summarize(sys.stdin.read()))
