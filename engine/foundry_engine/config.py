"""Process settings. Environment only; nothing here is a secret."""

from __future__ import annotations

import os

PROJECT = "foundry"
# Next free lattice port after signals-hardware :50951. See engine/README.md.
DEFAULT_GRPC_PORT = 51051
PRODUCT_CAPABILITY = "ontology"
# Model capabilities this engine must never advertise. It does not host one.
MODEL_CAPABILITIES = frozenset(
    {"thinking", "instruct", "complete", "decisions", "open-embedding", "extract"}
)


def grpc_port() -> int:
    raw = (os.environ.get("FOUNDRY_ENGINE_PORT") or "").strip()
    if not raw:
        return DEFAULT_GRPC_PORT
    return int(raw)


def bind_host() -> str:
    return (os.environ.get("FOUNDRY_ENGINE_BIND") or "127.0.0.1").strip() or "127.0.0.1"


def directory_target() -> str:
    """Kept for callers. Announce itself lives in s2s.directory_target."""
    from foundry_engine.s2s import directory_target as announce_directory

    return announce_directory()
