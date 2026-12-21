{ pkgs, inputs, ... }:

let
  dataRoot =
    let
      v = builtins.getEnv "SIGNALS_DATA_ROOT";
    in
    if v != "" then v else "/raid/signals";
  helixData = dataRoot + "/helix-foundry/helix";
  # The HelixDB server's toolchain (rust-toolchain.toml in the v3.10.0 input).
  helixRust = pkgs.rust-bin.fromRustupToolchainFile (inputs.helixdb + "/rust-toolchain.toml");
in
{
  overlays = [
    (import inputs.rust-overlay)
  ];

  # No minio-client: nixpkgs removed it. scripts/ensure-lab-namespace.sh uses
  # Signals' mc (its devenv still has one) and does not export AWS keys.
  # postgresql_16 matches the Signals-built impala_fdw.so. The unversioned
  # pkgs.postgresql on this nixpkgs is 18, which cannot load that .so.
  packages = [
    helixRust
    pkgs.pkg-config
    pkgs.openssl
    pkgs.clang
    pkgs.postgresql_16
    pkgs.dbmate
    pkgs.uv
  ];

  # The site is the Foundry UI. Node 24 matches package.json engines.
  languages.javascript = {
    enable = true;
    package = pkgs.nodejs_24;
    pnpm.enable = true;
  };

  # Lab Postgres lattice: 5438 cybersec, 5444 gaius, 5455 signals, 5477 foundry,
  # 5533 atelier, 5555 aegir, 5566 synth, 5599 optagent. This postmaster is the
  # app database and an impala_fdw client. It is not a second warehouse.
  services.postgres = {
    enable = true;
    package = pkgs.postgresql_16;
    port = 5477;
    listen_addresses = "127.0.0.1";
    initialDatabases = [{ name = "helix_foundry"; }];
  };

  env = {
    FOUNDRY_RUSTFS_ENDPOINT = "127.0.0.1:9010";
    FOUNDRY_RUSTFS_ACCESS_KEY = "rustfsadmin";
    FOUNDRY_RUSTFS_SECRET_KEY = "rustfsadmin";
    FOUNDRY_RUSTFS_BUCKET = "helix-foundry";
    HELIX_LOCAL__S3__ENDPOINT = "http://127.0.0.1:9010";
    HELIX_LOCAL__S3__ACCESS_KEY_ID = "rustfsadmin";
    HELIX_LOCAL__S3__SECRET_ACCESS_KEY = "rustfsadmin";
    HELIX_FOUNDRY__SYNC__DATA_BUCKET = "helix-foundry";
    HELIX_LOCAL__HELIX_URL = "http://127.0.0.1:6969";
    # App database on this devenv's Postgres. The process refuses to open it:
    # the app store is still mysqlDB. impala_fdw is registered here.
    FOUNDRY_PGPORT = "5477";
    DATABASE_URL = "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable";
    HELIX_DB_DSN = "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable";
    SIGNALS_ROOT = "${builtins.getEnv "HOME"}/local/src/wxs/signals";
    KRB5_CONFIG = "${builtins.getEnv "HOME"}/local/src/wxs/signals/.devenv/kdc/krb5.conf";
    SIGNALS_ENGINE_TARGET = "127.0.0.1:50551";
    SIGNALS_ADVERTISE_HOST = "tinybox.dev.vista.zndx.org";
    FOUNDRY_ADVERTISE_HOST = "tinybox.dev.vista.zndx.org";
    FOUNDRY_ENGINE_FORWARD = "gaius";
    FOUNDRY_ENGINE_PORT = "51051";
    FOUNDRY_ENGINE_BIND = "0.0.0.0";
    FOUNDRY_SITE_URL = "http://127.0.0.1:3000";
    FOUNDRY_ORIGIN = "http://127.0.0.1:3000";
    PKG_CONFIG_PATH = "${pkgs.openssl.dev}/lib/pkgconfig";
  };

  enterShell = ''
    echo "foundry lab: Postgres :5477 (dbmate, no MySQL); HelixDB :6969; RustFS bucket helix-foundry"
    echo "foundry lab: the Go store still speaks MySQL, so it refuses HELIX_DB_DSN until that port lands"
  '';

  # HelixDB is a devenv process. The build is a task so the process itself
  # only execs the binary and can be health-checked. No MySQL beside Postgres.
  tasks."foundry:helix-build" = {
    exec = ''
      set -euo pipefail
      src="${inputs.helixdb}"
      state="''${DEVENV_STATE}/helix"
      mkdir -p "$state/bin" "${helixData}"
      export CARGO_HOME="$state/cargo"
      export PKG_CONFIG_PATH="${pkgs.openssl.dev}/lib/pkgconfig''${PKG_CONFIG_PATH:+:}$PKG_CONFIG_PATH"
      bin="$state/bin/server"
      mark="$state/rev"
      rev="v3.10.0"
      if [[ -x "$bin" && "$(cat "$mark" 2>/dev/null || true)" == "$rev" ]]; then
        exit 0
      fi
      cargo build --locked --manifest-path "$src/Cargo.toml" \
        --target-dir "$state/target" --release -p server --bin server
      cp "$state/target/release/server" "$bin"
      echo "$rev" > "$mark"
    '';
    before = [ "devenv:processes:helix" ];
  };

  processes.helix = {
    exec = ''
      set -euo pipefail
      bin="''${DEVENV_STATE}/helix/bin/server"
      if [[ ! -x "$bin" ]]; then
        echo "HelixDB binary missing. devenv runs foundry:helix-build before this process." >&2
        exit 1
      fi
      mkdir -p "${helixData}"
      export HELIX_DATA_DIR="${helixData}"
      export HELIX_HTTP_ADDR="127.0.0.1:6969"
      export HELIX_GRPC_ADDR="127.0.0.1:6970"
      export DB_PATH="db/"
      export RUST_LOG="''${RUST_LOG:-server=info,db=info,slatedb=info}"
      cd "''${DEVENV_STATE}/helix"
      exec "$bin"
    '';
    ready = {
      exec = "curl -sf -o /dev/null http://127.0.0.1:6969/healthz";
      initial_delay = 2;
      period = 2;
      probe_timeout = 2;
      failure_threshold = 30;
    };
  };

  tasks."foundry:namespace" = {
    exec = ''
      set -euo pipefail
      "$DEVENV_ROOT/scripts/ensure-lab-namespace.sh"
    '';
    after = [ "devenv:processes:postgres" ];
    before = [ "devenv:processes:helix" ];
  };

  tasks."foundry:impala-fdw" = {
    exec = ''
      set -euo pipefail
      "$DEVENV_ROOT/scripts/warehouse/install_impala_fdw.sh"
    '';
    after = [ "devenv:processes:postgres" "foundry:namespace" ];
  };

  # Local UI against the mock WFE (signed in as Ada). The Go API still
  # refuses Postgres, so this is the UI the lab can actually open.
  processes.foundry-ui = {
    exec = ''
      set -euo pipefail
      cd "$DEVENV_ROOT"
      if [[ ! -d node_modules/next ]]; then
        pnpm install --frozen-lockfile
      fi
      exec pnpm dev:mock:local
    '';
    ready = {
      exec = "curl -sf -o /dev/null http://127.0.0.1:3000/";
      initial_delay = 5;
      period = 3;
      probe_timeout = 3;
      failure_threshold = 80;
    };
  };

  processes.foundry-engine = {
    exec = ''
      set -euo pipefail
      cd "$DEVENV_ROOT"
      export PATH="$HOME/.local/bin:$PATH"
      exec uv run --project engine python -m foundry_engine
    '';
    ready = {
      exec = "bash -c '</dev/tcp/127.0.0.1/51051'";
      initial_delay = 2;
      period = 2;
      probe_timeout = 2;
      failure_threshold = 30;
    };
  };

  tasks."foundry:dbmate" = {
    exec = ''
      set -euo pipefail
      dbmate --url "$DATABASE_URL" --migrations-dir "$DEVENV_ROOT/db/migrations" --no-dump-schema up
    '';
    after = [ "devenv:processes:postgres" "foundry:namespace" ];
  };
}
