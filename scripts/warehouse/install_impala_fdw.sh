#!/usr/bin/env bash
# Register the Signals-built impala_fdw on Foundry's devenv Postgres.
# Impala, Kudu, and RustFS stay Signals services. This postmaster is a client.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SIGNALS_ROOT="${SIGNALS_ROOT:-$HOME/local/src/wxs/signals}"
SO="${IMPALA_FDW_SO:-$SIGNALS_ROOT/.devenv/pg-ext/lib/impala_fdw.so}"
if [[ ! -f "$SO" ]]; then
  SO="$SIGNALS_ROOT/components/impala_fdw/impala_fdw.so"
fi
if [[ ! -f "$SO" ]]; then
  echo "impala_fdw.so not found. Set IMPALA_FDW_SO or SIGNALS_ROOT (built Signals FDW)." >&2
  exit 1
fi
EXT_DIR="${FOUNDRY_PG_EXT_DIR:-$ROOT/.devenv/pg-ext}"
mkdir -p "$EXT_DIR/lib"
# Never cp -f over a mapped .so (the postmaster SIGBUS). Install via tmp+mv.
tmp="$EXT_DIR/lib/impala_fdw.so.new"
cp -f "$SO" "$tmp"
mv -f "$tmp" "$EXT_DIR/lib/impala_fdw.so"
FDW_SO="$EXT_DIR/lib/impala_fdw.so"

KEYTAB="${IMPALA_FDW_KEYTAB:-$SIGNALS_ROOT/.devenv/kdc/signals.keytab}"
if [[ ! -f "$KEYTAB" ]]; then
  echo "Kerberos keytab missing: $KEYTAB" >&2
  exit 1
fi
HS2_HOST="${IMPALA_HS2_HOST:-tinybox.dev.vista.zndx.org}"
KUDU_MASTERS="${KUDU_MASTERS:-tinybox.dev.vista.zndx.org:7051}"
PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-${FOUNDRY_PGPORT:-5477}}"
PGDATABASE="${PGDATABASE:-helix_foundry}"

if ! pg_isready -h "$PGHOST" -p "$PGPORT" -q; then
  echo "Foundry Postgres ${PGHOST}:${PGPORT} is not accepting connections" >&2
  exit 1
fi

SQL="$ROOT/scripts/warehouse/impala-fdw.sql"
sed \
  -e "s|__FDW_SO__|$FDW_SO|g" \
  -e "s|__KEYTAB__|$KEYTAB|g" \
  -e "s|__HS2_HOST__|$HS2_HOST|g" \
  -e "s|__KUDU_MASTERS__|$KUDU_MASTERS|g" \
  "$SQL" | psql -h "$PGHOST" -p "$PGPORT" -d "$PGDATABASE" -v ON_ERROR_STOP=1

echo "impala_fdw on ${PGDATABASE} at ${PGHOST}:${PGPORT} → HS2 ${HS2_HOST}:21050"
echo "The postmaster needs KRB5_CONFIG=${SIGNALS_ROOT}/.devenv/kdc/krb5.conf (devenv.nix)."
