#!/usr/bin/env bash
# Stop helper for foundry.service. Stops the lattice engine, then the compose stack.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PATH="/usr/local/bin:/usr/bin:/bin:${HOME}/.nix-profile/bin:${HOME}/.local/bin:${PATH:-}"
PID_FILE="${FOUNDRY_ENGINE_PID_FILE:-/tmp/foundry-lattice-engine.pid}"

echo "foundry.service: stopping lattice engine"
if [[ -f "$PID_FILE" ]]; then
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    kill -9 "$pid" 2>/dev/null || true
  fi
  rm -f "$PID_FILE"
fi

echo "foundry.service: stopping Foundry (docker compose stop)"
/bin/bash -lc "cd \"$ROOT\" && docker compose stop" || true
