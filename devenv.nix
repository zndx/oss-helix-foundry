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
  packages = [
    helixRust
    pkgs.pkg-config
    pkgs.openssl
    pkgs.clang
    pkgs.postgresql
  ];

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
    # The database scripts/ensure-lab-namespace.sh creates. The process refuses
    # to open it: the app store is still mysqlDB.
    HELIX_DB_DSN = "postgres://127.0.0.1:5455/helix_foundry?sslmode=disable";
    SIGNALS_ENGINE_TARGET = "127.0.0.1:50551";
    FOUNDRY_ENGINE_FORWARD = "gaius";
    FOUNDRY_ENGINE_PORT = "51051";
    PKG_CONFIG_PATH = "${pkgs.openssl.dev}/lib/pkgconfig";
  };

  enterShell = ''
    echo "foundry lab: bucket helix-foundry on RustFS :9010; database helix_foundry on Postgres :5455; HelixDB :6969 from source"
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
    before = [ "devenv:processes:helix" ];
  };
}
