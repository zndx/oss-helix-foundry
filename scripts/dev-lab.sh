#!/bin/sh
# Local UI against the lab API (Postgres), not the mock WFE.
# FOUNDRY_ORIGIN's host is the only Host /papi accepts. On this lab that is
# the box FQDN, reached over Warp. The process binds every interface so that
# route can land; a LAN Host is still refused.
set -eu
cd "$(dirname "$0")/.."
advertise="${FOUNDRY_ADVERTISE_HOST:-tinybox.dev.vista.zndx.org}"
export FOUNDRY_ADVERTISE_HOST="$advertise"
ui_port="${FOUNDRY_UI_PORT:-3000}"
export NEXT_PUBLIC_FOUNDRY_MODE=local
export HELIX_WFE_ORIGIN="${HELIX_WFE_ORIGIN:-http://127.0.0.1:8082}"
export FOUNDRY_ORIGIN="${FOUNDRY_ORIGIN:-http://${advertise}:${ui_port}}"
export FOUNDRY_LOCAL_TOKEN="${FOUNDRY_LOCAL_TOKEN:?set FOUNDRY_LOCAL_TOKEN to the API site token}"
export NEXT_TELEMETRY_DISABLED=1
health="${FOUNDRY_HEALTH_URL:-http://127.0.0.1:8083/readyz}"
for _ in $(seq 1 90); do
  if curl -sf -o /dev/null "$health"; then
    break
  fi
  sleep 2
done
exec pnpm exec next dev --port "$ui_port" --hostname 0.0.0.0
