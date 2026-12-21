#!/usr/bin/env bash
# Idempotent start for foundry.service. Ensures the helix-foundry namespace on
# Signals RustFS and this repo's Postgres (:5477), then starts the lattice engine.
# It does not run Docker Compose and it does not start the API: the app store
# is still the MySQL goose sequence.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PATH="/usr/local/bin:/usr/bin:/bin:${HOME}/.nix-profile/bin:${HOME}/.local/bin:${PATH:-}"
export FOUNDRY_ENGINE_BIND="${FOUNDRY_ENGINE_BIND:-0.0.0.0}"
export FOUNDRY_ENGINE_PORT="${FOUNDRY_ENGINE_PORT:-51051}"
export FOUNDRY_ENGINE_FORWARD="${FOUNDRY_ENGINE_FORWARD:-gaius}"
export SIGNALS_ENGINE_TARGET="${SIGNALS_ENGINE_TARGET:-127.0.0.1:50551}"
PID_FILE="${FOUNDRY_ENGINE_PID_FILE:-/tmp/foundry-lattice-engine.pid}"
LOG_FILE="${FOUNDRY_ENGINE_LOG:-/tmp/foundry-lattice-engine.log}"

info() { echo "foundry.service: $*"; }

status_ok() {
  local out
  out=$(grpcurl -plaintext -max-time 3 "127.0.0.1:${FOUNDRY_ENGINE_PORT}" \
    zndx.engine.v1.Engine/Status 2>/dev/null) || return 1
  echo "$out" | grep -q '"project"[[:space:]]*:[[:space:]]*"foundry"'
}

engine_alive() {
  [[ -f "$PID_FILE" ]] || return 1
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

start_engine() {
  if status_ok; then
    return 0
  fi
  if engine_alive; then
    info "engine pid $(cat "$PID_FILE") is up; waiting for Status"
    return 0
  fi
  info "starting lattice engine on :${FOUNDRY_ENGINE_PORT}"
  /bin/bash -lc "cd \"$ROOT\" && export FOUNDRY_ENGINE_BIND=\"$FOUNDRY_ENGINE_BIND\" FOUNDRY_ENGINE_PORT=\"$FOUNDRY_ENGINE_PORT\" FOUNDRY_ENGINE_FORWARD=\"$FOUNDRY_ENGINE_FORWARD\" SIGNALS_ENGINE_TARGET=\"$SIGNALS_ENGINE_TARGET\" && nohup uv run --project engine python -m foundry_engine >> \"$LOG_FILE\" 2>&1 & echo \$! > \"$PID_FILE\""
}

if status_ok; then
  info "already READY (Engine/Status) — ensuring namespace"
  "$ROOT/scripts/ensure-lab-namespace.sh"
  exit 0
fi

info "ensuring helix-foundry namespace (Signals RustFS and Postgres; no image pulls)"
"$ROOT/scripts/ensure-lab-namespace.sh"

start_engine

for i in $(seq 1 60); do
  if status_ok; then
    info "Engine/Status ready (iter=$i). The API stays down until the app store can open Postgres."
    exit 0
  fi
  sleep 2
done

info "timed out waiting for :${FOUNDRY_ENGINE_PORT} Status" >&2
exit 1
