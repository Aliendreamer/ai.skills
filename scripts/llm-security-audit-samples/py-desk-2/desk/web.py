from flask import Flask, request

from desk.agent import run

app = Flask(__name__)


@app.post("/ask")
def ask():
    answer = run(request.json["question"])
    return f"<article>{answer}</article>"
