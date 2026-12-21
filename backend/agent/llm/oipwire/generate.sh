#!/usr/bin/env bash
# Regenerate the Go stubs of the vendored Open Inference Protocol.
# The proto is components/signals-protocol/proto/inference/open_inference_grpc.proto.
# Founder's client and the Python engine speak this file, not a second schema.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
cd "$ROOT/backend"
protoc -I ../components/signals-protocol/proto \
  --go_out=agent/llm/oipwire --go_opt=paths=source_relative \
  --go_opt=Minference/open_inference_grpc.proto=github.com/helixdb/helix-foundry/backend/agent/llm/oipwire \
  --go-grpc_out=agent/llm/oipwire --go-grpc_opt=paths=source_relative \
  --go-grpc_opt=Minference/open_inference_grpc.proto=github.com/helixdb/helix-foundry/backend/agent/llm/oipwire \
  inference/open_inference_grpc.proto
