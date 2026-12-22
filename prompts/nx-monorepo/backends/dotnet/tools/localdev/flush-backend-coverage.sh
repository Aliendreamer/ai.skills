#!/usr/bin/env bash
# flush-backend-coverage.sh <compose command...>: finish the backend's coverage run. Called by e2e-coverage.sh.
# `dotnet-coverage shutdown <session>` stops the collect session, writes the cobertura, and exits the
# server — the documented reliable path for a long-running server (signals to the collector don't flush).
set -euo pipefail
"$@" exec -T backend dotnet-coverage shutdown ccbackend 2>/dev/null
