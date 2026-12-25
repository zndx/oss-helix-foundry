#!/usr/bin/env bash
# Regenerate the Python stubs this engine commits.
# Sources: engine/foundry_engine/proto/foundry_engine.proto and the vendored
# signals-protocol (zndx.engine.v1 and KServe OIP). Imports are rewritten to
# foundry_engine.generated so the package imports without a path hack.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
GEN=engine/foundry_engine/generated
mkdir -p "$GEN"
touch "$GEN/__init__.py"

uv run --project engine --group dev python -m grpc_tools.protoc \
  -I engine/foundry_engine/proto \
  --python_out="$GEN" --pyi_out="$GEN" --grpc_python_out="$GEN" \
  engine/foundry_engine/proto/foundry_engine.proto

uv run --project engine --group dev python -m grpc_tools.protoc \
  -I components/signals-protocol/proto \
  --python_out="$GEN" --pyi_out="$GEN" --grpc_python_out="$GEN" \
  components/signals-protocol/proto/zndx/engine/v1/engine.proto \
  components/signals-protocol/proto/zndx/foundry/v1/foundry.proto \
  components/signals-protocol/proto/inference/open_inference_grpc.proto

uv run --project engine --group dev python -m grpc_tools.protoc \
  -I backend/pb/proto \
  --python_out="$GEN" --pyi_out="$GEN" --grpc_python_out="$GEN" \
  backend/pb/proto/ontology_agent/v1/agent.proto

find "$GEN" -type d -not -name __pycache__ -exec touch {}/__init__.py \;

sed -i 's/^import foundry_engine_pb2/from . import foundry_engine_pb2/' \
  "$GEN/foundry_engine_pb2_grpc.py"

find "$GEN/zndx" "$GEN/inference" "$GEN/ontology_agent" \( -name '*_pb2.py' -o -name '*_pb2.pyi' -o -name '*_pb2_grpc.py' \) -print0 |
  while IFS= read -r -d '' f; do
    sed -i -E 's/^from (zndx|inference)\./from foundry_engine.generated.\1./' "$f"
    sed -i -E 's/^from inference import /from foundry_engine.generated.inference import /' "$f"
    sed -i -E 's/^import open_inference_grpc_pb2/from . import open_inference_grpc_pb2/' "$f"
    sed -i -E 's/^from ontology_agent\./from foundry_engine.generated.ontology_agent./' "$f"
    sed -i -E 's/^import agent_pb2/from . import agent_pb2/' "$f"
  done

echo "proto: $(find "$GEN" -name '*_pb2_grpc.py' | sed "s|$GEN/||" | tr '\n' ' ')"
