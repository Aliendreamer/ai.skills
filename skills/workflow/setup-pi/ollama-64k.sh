#!/bin/sh
# ollama-64k <model>: makes <model>-64k in Ollama and prints its name. Same weights, no second
# download, but a 65536-token context: Ollama's default (4096 on cards under 24 GB) is too small for an agent.
set -eu
url=${OLLAMA_URL:-http://127.0.0.1:11434}
model=$1
case $model in
  *[!A-Za-z0-9._:/-]*) echo "ollama-64k: not a model name: $model" >&2; exit 1 ;;
  *-64k) echo "$model"; exit ;;
  *:*) ;;
  *) model=$model:latest ;;
esac
if ! curl -fsS -m 5 "$url/api/version" >/dev/null 2>&1; then
  echo "ollama-64k: Ollama doesn't answer at $url. Start it, or set OLLAMA_URL in config.conf" >&2
  exit 1
fi
if ! curl -fsS -m 60 "$url/api/create" -o /dev/null \
  -d "{\"model\":\"$model-64k\",\"from\":\"$model\",\"parameters\":{\"num_ctx\":65536},\"stream\":false}"; then
  echo "ollama-64k: can't use $model. Is it downloaded? ollama pull $model" >&2
  exit 1
fi
echo "$model-64k"
