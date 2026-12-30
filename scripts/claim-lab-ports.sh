#!/bin/sh
# Pick the lab's UI, API, and health ports, leaving any listener Metaflow
# (or anyone else) already holds. Both Foundry processes source this under
# one lock so they publish the same origin.
#
# Preferred bases are Metaflow's host ports: UI 3000, migration 8082, UI
# API 8083. A taken port walks forward. The choice is reused while every
# recorded port is still free, so a later start does not move the site.
set -eu

state="${DEVENV_STATE:-$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)/.devenv/state}"
file="$state/lab-ports.env"
lock="$state/lab-ports.lock"
advertise="${FOUNDRY_ADVERTISE_HOST:-tinybox.dev.vista.zndx.org}"
mkdir -p "$state"

port_busy() {
  # /proc prints the port as four hex digits (0BB8). printf %X omits the
  # leading zeros (BB8), so compare the numeric value.
  awk -v want="$1" '
    BEGIN { found = 0 }
    NF >= 4 && $4 == "0A" {
      n = split($2, addr, ":")
      if (strtonum("0x" addr[n]) == want) found = 1
    }
    END { exit !found }
  ' /proc/net/tcp /proc/net/tcp6
}

first_free() {
  p=$1
  shift
  while :; do
    taken=0
    for reserved in "$@"; do
      if [ "$reserved" = "$p" ]; then
        taken=1
      fi
    done
    if [ "$taken" -eq 0 ] && ! port_busy "$p"; then
      printf '%s\n' "$p"
      return
    fi
    p=$((p + 1))
    if [ "$p" -gt 65535 ]; then
      echo "claim-lab-ports: no free port" >&2
      exit 1
    fi
  done
}

# The lock lives only in this subshell. A recorded choice is kept, even
# once we are the listener: a busy port is not by itself a reason to move.
# Delete the file to choose again.
(
  flock 9
  have=0
  if [ -f "$file" ]; then
    # shellcheck disable=SC1090
    . "$file"
    if [ -n "${FOUNDRY_UI_PORT:-}" ] && [ -n "${FOUNDRY_API_PORT:-}" ] && [ -n "${FOUNDRY_HEALTH_PORT:-}" ]; then
      have=1
    fi
  fi
  if [ "$have" -eq 0 ]; then
    FOUNDRY_UI_PORT=$(first_free 3000)
    FOUNDRY_API_PORT=$(first_free 8082 "$FOUNDRY_UI_PORT")
    FOUNDRY_HEALTH_PORT=$(first_free 8083 "$FOUNDRY_UI_PORT" "$FOUNDRY_API_PORT")
    cat >"$file" <<EOF
FOUNDRY_UI_PORT=$FOUNDRY_UI_PORT
FOUNDRY_API_PORT=$FOUNDRY_API_PORT
FOUNDRY_HEALTH_PORT=$FOUNDRY_HEALTH_PORT
EOF
  fi
) 9>"$lock"

# shellcheck disable=SC1090
. "$file"

FOUNDRY_ORIGIN="http://${advertise}:${FOUNDRY_UI_PORT}"
FOUNDRY_SITE_URL=$FOUNDRY_ORIGIN
HELIX_LOCAL__SITE_ORIGIN=$FOUNDRY_ORIGIN
FOUNDRY_API_URL="http://${advertise}:${FOUNDRY_API_PORT}"
HELIX_WFE_ORIGIN="http://127.0.0.1:${FOUNDRY_API_PORT}"
HELIX_LOCAL__LISTEN__REST="0.0.0.0:${FOUNDRY_API_PORT}"
HELIX_LOCAL__LISTEN__HEALTH="127.0.0.1:${FOUNDRY_HEALTH_PORT}"
HELIX_LOCAL__MCP_PORT=$FOUNDRY_API_PORT
FOUNDRY_HEALTH_URL="http://127.0.0.1:${FOUNDRY_HEALTH_PORT}/readyz"
export FOUNDRY_UI_PORT FOUNDRY_API_PORT FOUNDRY_HEALTH_PORT
export FOUNDRY_ORIGIN FOUNDRY_SITE_URL HELIX_LOCAL__SITE_ORIGIN
export FOUNDRY_API_URL HELIX_WFE_ORIGIN
export HELIX_LOCAL__LISTEN__REST HELIX_LOCAL__LISTEN__HEALTH HELIX_LOCAL__MCP_PORT
export FOUNDRY_HEALTH_URL
