{ pkgs, inputs, ... }:

let
  dataRoot =
    let
      v = builtins.getEnv "SIGNALS_DATA_ROOT";
    in
    if v != "" then v else "/raid/signals";
  helixData = dataRoot + "/helix-foundry/helix";
  # Preferred ports. Metaflow publishes the same numbers on 0.0.0.0
  # (UI :3000, migration :8082, UI API :8083). scripts/claim-lab-ports.sh
  # walks forward from these at process start: Nix reads /proc/net/tcp as
  # empty, and devenv 2.1's ports.*.allocate does not see a wildcard bind.
  advertise = "tinybox.dev.vista.zndx.org";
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
    # App database on this devenv's Postgres. impala_fdw is registered here.
    # The API rewrites the store's MySQL statements (store/pgdialect).
    FOUNDRY_PGPORT = "5477";
    DATABASE_URL = "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable";
    HELIX_DB_DSN = "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable";
    SIGNALS_ROOT = "${builtins.getEnv "HOME"}/local/src/wxs/signals";
    KRB5_CONFIG = "${builtins.getEnv "HOME"}/local/src/wxs/signals/.devenv/kdc/krb5.conf";
    SIGNALS_ENGINE_TARGET = "127.0.0.1:50551";
    SIGNALS_ADVERTISE_HOST = "tinybox.dev.vista.zndx.org";
    FOUNDRY_ADVERTISE_HOST = "tinybox.dev.vista.zndx.org";
    # Founder's model calls go to this process over OIP. The engine does not
    # run vLLM; it forwards the capability to the peer that does.
    HELIX_FOUNDRY__ENGINE__TARGET = "127.0.0.1:51051";
    FOUNDRY_ENGINE_FORWARD = "gaius";
    FOUNDRY_ENGINE_PORT = "51051";
    FOUNDRY_ENGINE_BIND = "0.0.0.0";
    # User-facing listeners bind every interface and answer only as the box
    # FQDN. Warp's private route is the auth boundary: /papi refuses any
    # other Host, including the LAN address. The Next process still calls
    # the API on loopback. These are the preferred ports; claim-lab-ports.sh
    # overrides them in the API and UI processes when one is already taken.
    # vLLM holds :8081 and Nautilus holds :50061. gRPC stays on loopback
    # at 50062.
    FOUNDRY_SITE_URL = "http://${advertise}:3000";
    FOUNDRY_ORIGIN = "http://${advertise}:3000";
    FOUNDRY_UI_PORT = "3000";
    HELIX_LOCAL__LISTEN__REST = "0.0.0.0:8082";
    HELIX_LOCAL__LISTEN__GRPC = "127.0.0.1:50062";
    HELIX_LOCAL__LISTEN__HEALTH = "127.0.0.1:8083";
    HELIX_LOCAL__MCP_PORT = "8082";
    FOUNDRY_API_URL = "http://${advertise}:8082";
    HELIX_WFE_ORIGIN = "http://127.0.0.1:8082";
    FOUNDRY_HEALTH_URL = "http://127.0.0.1:8083/readyz";
    HELIX_LOCAL__SITE_ORIGIN = "http://${advertise}:3000";
    # The local install's site token, shared by the API and the UI. It is not
    # a hosted secret. The connector key is 32 zero bytes, the same fixture
    # the config tests use, and it only seals credentials on this machine.
    HELIX_LOCAL__SITE_TOKEN = "foundry-lab-site-token-0123456789abcd";
    FOUNDRY_LOCAL_TOKEN = "foundry-lab-site-token-0123456789abcd";
    HELIX_FOUNDRY__CONNECTORS__CURRENT_KEY = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
    HELIX_FOUNDRY__AI__DEFAULT__PROVIDER = "none";
    PKG_CONFIG_PATH = "${pkgs.openssl.dev}/lib/pkgconfig";
  };

  enterShell = ''
    echo "foundry lab: Postgres :5477 (dbmate, no MySQL); HelixDB :6969; RustFS bucket helix-foundry"
    echo "foundry lab: API and UI ports yield to Metaflow (UI from :3000, API from :8082, health from :8083)"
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

  # Go 1.26.3 is the module's toolchain (/tmp/go when the nixpkgs go is older).
  tasks."foundry:api-build" = {
    exec = ''
      set -euo pipefail
      if [[ -x /tmp/go/bin/go ]]; then
        export PATH="/tmp/go/bin:$PATH"
      fi
      if ! command -v go >/dev/null; then
        echo "go 1.26.3 is required to build the API" >&2
        exit 1
      fi
      cd "$DEVENV_ROOT/backend"
      mkdir -p "$DEVENV_STATE/bin"
      go build -o "$DEVENV_STATE/bin/foundry" ./cmd/foundry
    '';
    before = [ "devenv:processes:foundry-api" ];
    after = [ "devenv:processes:postgres" "foundry:dbmate" ];
  };

  processes.foundry-api = {
    exec = ''
      set -euo pipefail
      bin="''${DEVENV_STATE}/bin/foundry"
      if [[ ! -x "$bin" ]]; then
        echo "foundry binary missing. devenv runs foundry:api-build before this process." >&2
        exit 1
      fi
      . "$DEVENV_ROOT/scripts/claim-lab-ports.sh"; exec "$bin" --config "$DEVENV_ROOT/backend/cmd/foundry/foundry.yaml"
    '';
    ready = {
      exec = ''
        set -eu; . "''${DEVENV_STATE}/lab-ports.env"; curl -sf -o /dev/null "http://127.0.0.1:''${FOUNDRY_HEALTH_PORT}/readyz"
      '';
      initial_delay = 2;
      period = 2;
      probe_timeout = 2;
      failure_threshold = 60;
    };
  };

  # Local UI against the lab API (Postgres), not the mock.
  processes.foundry-ui = {
    exec = ''
      set -euo pipefail
      cd "$DEVENV_ROOT"
      if [[ ! -d node_modules/next ]]; then
        pnpm install --frozen-lockfile
      fi
      . "$DEVENV_ROOT/scripts/claim-lab-ports.sh"; exec "$DEVENV_ROOT/scripts/dev-lab.sh"
    '';
    ready = {
      exec = ''
        set -eu; . "''${DEVENV_STATE}/lab-ports.env"; curl -sf -o /dev/null "http://127.0.0.1:''${FOUNDRY_UI_PORT}/"
      '';
      initial_delay = 5;
      period = 3;
      probe_timeout = 3;
      failure_threshold = 80;
    };
  };

  processes.foundry-engine = {
    # The engine reads the API at start. Waiting keeps a cold start from
    # giving up while the API is still migrating.
    after = [ "devenv:processes:foundry-api" ];
    exec = ''
      set -euo pipefail
      cd "$DEVENV_ROOT"
      export PATH="$HOME/.local/bin:$PATH"
      . "$DEVENV_ROOT/scripts/claim-lab-ports.sh"; exec uv run --project engine python -m foundry_engine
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
