#!/usr/bin/env bash
# flush-backend-coverage.sh <compose command...>: finish the backend's coverage run. Called by e2e-coverage.sh.
# c8 writes the report once the server exits. Signal the server itself: the container's PID 1 is the shell.
set -euo pipefail
"$@" exec -T backend pkill -TERM -f '^node src/main.ts'
