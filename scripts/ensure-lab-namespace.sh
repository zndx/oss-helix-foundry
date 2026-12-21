#!/usr/bin/env bash
# The helix-foundry namespace on the Signals services this machine already runs.
# RustFS is 127.0.0.1:9010 (bucket helix-foundry). Postgres is 127.0.0.1:5455
# (database helix_foundry). This does not start either service, and it does
# not apply Foundry's MySQL migrations.
set -euo pipefail

PGHOST="${FOUNDRY_PGHOST:-127.0.0.1}"
PGPORT="${FOUNDRY_PGPORT:-5455}"
DB="${FOUNDRY_PGDATABASE:-helix_foundry}"
BUCKET="${FOUNDRY_RUSTFS_BUCKET:-helix-foundry}"
ADDRESS="${FOUNDRY_RUSTFS_ENDPOINT:-127.0.0.1:9010}"
ACCESS="${FOUNDRY_RUSTFS_ACCESS_KEY:-rustfsadmin}"
SECRET="${FOUNDRY_RUSTFS_SECRET_KEY:-rustfsadmin}"

if [[ ! "$DB" =~ ^[a-z_][a-z0-9_]*$ ]]; then
  echo "foundry namespace: database name must be a plain identifier" >&2
  exit 1
fi
if [[ ! "$BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]; then
  echo "foundry namespace: bucket name is not an S3 bucket name" >&2
  exit 1
fi

if ! pg_isready -h "$PGHOST" -p "$PGPORT" -q; then
  echo "foundry namespace: Signals Postgres ${PGHOST}:${PGPORT} is not accepting connections" >&2
  exit 1
fi
exists="$(psql -h "$PGHOST" -p "$PGPORT" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='${DB}'")"
if [[ "$exists" != "1" ]]; then
  psql -h "$PGHOST" -p "$PGPORT" -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB}"
fi
echo "foundry namespace: database ${DB} on ${PGHOST}:${PGPORT}"

mc_bin=""
if [[ -x "${HOME}/local/src/wxs/signals/.devenv/profile/bin/mc" ]]; then
  mc_bin="${HOME}/local/src/wxs/signals/.devenv/profile/bin/mc"
elif command -v mc >/dev/null 2>&1; then
  mc_bin="$(command -v mc)"
else
  echo "foundry namespace: mc is not on PATH (Signals RustFS client)" >&2
  exit 1
fi
client_dir="${FOUNDRY_RUSTFS_CLIENT_DIR:-${TMPDIR:-/tmp}/foundry-rustfs-mc}"
mkdir -p "$client_dir"
# Signals' mc wrapper binds alias "local" from RUSTFS_*. Set those. Do not
# export AWS_ACCESS_KEY_ID: an ambient key is picked up by every S3 client.
export RUSTFS_CLIENT_CONFIG_DIR="$client_dir"
export RUSTFS_ADDRESS="$ADDRESS"
export RUSTFS_ACCESS_KEY="$ACCESS"
export RUSTFS_SECRET_KEY="$SECRET"
"$mc_bin" mb --ignore-existing "local/${BUCKET}" >/dev/null
echo "foundry namespace: bucket ${BUCKET} on ${ADDRESS}"
