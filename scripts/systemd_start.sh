#!/usr/bin/env bash
# Idempotent start for foundry.service. Brings the local Foundry stack up,
# then the lattice engine, and waits until the site answers and
# Engine/Status reports project=foundry.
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

site_ok() {
  curl -sf --max-time 3 -o /dev/null http://127.0.0.1:3000/
}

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
  # Login shell so uv and the advertise host resolve as they do for the operator.
  /bin/bash -lc "cd \"$ROOT\" && export FOUNDRY_ENGINE_BIND=\"$FOUNDRY_ENGINE_BIND\" FOUNDRY_ENGINE_PORT=\"$FOUNDRY_ENGINE_PORT\" FOUNDRY_ENGINE_FORWARD=\"$FOUNDRY_ENGINE_FORWARD\" SIGNALS_ENGINE_TARGET=\"$SIGNALS_ENGINE_TARGET\" && nohup uv run --project engine python -m foundry_engine >> \"$LOG_FILE\" 2>&1 & echo \$! > \"$PID_FILE\""
}

if site_ok && status_ok; then
  info "already READY (site + Engine/Status) — skip up"
  exit 0
fi

info "starting Foundry (docker compose up -d --wait)"
if ! /bin/bash -lc "cd \"$ROOT\" && docker compose up -d --wait"; then
  info "compose reported failure — will still poll"
fi

start_engine

for i in $(seq 1 200); do
  if site_ok && status_ok; then
    info "site + Engine/Status ready (iter=$i)"
    exit 0
  fi
  sleep 5
done

info "timed out waiting for :3000 and :${FOUNDRY_ENGINE_PORT} Status" >&2
exit 1
