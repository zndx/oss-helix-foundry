#!/bin/sh
# Local UI against the lab API (Postgres), not the mock WFE.
# FOUNDRY_ORIGIN's host is the only Host /papi accepts.
set -eu
cd "$(dirname "$0")/.."
export NEXT_PUBLIC_FOUNDRY_MODE=local
export HELIX_WFE_ORIGIN="${HELIX_WFE_ORIGIN:-http://127.0.0.1:8082}"
export FOUNDRY_ORIGIN="${FOUNDRY_ORIGIN:-http://127.0.0.1:3000}"
export FOUNDRY_LOCAL_TOKEN="${FOUNDRY_LOCAL_TOKEN:?set FOUNDRY_LOCAL_TOKEN to the API site token}"
export NEXT_TELEMETRY_DISABLED=1
for _ in $(seq 1 90); do
  if curl -sf -o /dev/null http://127.0.0.1:8083/readyz; then
    break
  fi
  sleep 2
done
exec pnpm exec next dev --port 3000 --hostname 127.0.0.1
