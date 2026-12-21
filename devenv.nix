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
  ];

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
    HELIX_DB_DSN = "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable";
    SIGNALS_ROOT = "${builtins.getEnv "HOME"}/local/src/wxs/signals";
    KRB5_CONFIG = "${builtins.getEnv "HOME"}/local/src/wxs/signals/.devenv/kdc/krb5.conf";
    SIGNALS_ENGINE_TARGET = "127.0.0.1:50551";
    FOUNDRY_ENGINE_FORWARD = "gaius";
    FOUNDRY_ENGINE_PORT = "51051";
    PKG_CONFIG_PATH = "${pkgs.openssl.dev}/lib/pkgconfig";
  };

  enterShell = ''
    echo "foundry lab: bucket helix-foundry on RustFS :9010; Postgres :5477 database helix_foundry (impala_fdw); HelixDB :6969 from source"
    echo "foundry lab: the app store still opens MySQL only, so this DSN is refused until that store exists"
  '';

  processes.helix = {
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
      if [[ ! -x "$bin" || "$(cat "$mark" 2>/dev/null || true)" != "$rev" ]]; then
        cargo build --locked --manifest-path "$src/Cargo.toml" \
          --target-dir "$state/target" --release -p server --bin server
        cp "$state/target/release/server" "$bin"
        echo "$rev" > "$mark"
      fi
      export HELIX_DATA_DIR="${helixData}"
      export HELIX_HTTP_ADDR="127.0.0.1:6969"
      export HELIX_GRPC_ADDR="127.0.0.1:6970"
      export DB_PATH="db/"
      export RUST_LOG="''${RUST_LOG:-server=info,db=info,slatedb=info}"
      cd "$state"
      exec "$bin"
    '';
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
    before = [ "devenv:processes:helix" ];
  };
}
