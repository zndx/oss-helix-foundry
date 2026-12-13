"""KServe Open Inference Protocol face.

The engine is live. It has no resident model, so ModelReady is false and
inference RPCs refuse. ModelStreamInfer is implemented, as the protocol
requires of every peer; the stream refuses rather than pretending to infer.
"""

from __future__ import annotations

import grpc

from foundry_engine import __version__
from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc
from foundry_engine.server import refusal

EXTENSIONS = ("zndx.engine.v1.Engine", "foundry.engine.FoundryEngine")


class OipInferenceServicer(opb_grpc.GRPCInferenceServiceServicer):
    def ServerLive(self, request, context):
        return opb.ServerLiveResponse(live=True)

    def ServerReady(self, request, context):
        return opb.ServerReadyResponse(ready=True)

    def ModelReady(self, request, context):
        return opb.ModelReadyResponse(ready=False)

    def ServerMetadata(self, request, context):
        return opb.ServerMetadataResponse(
            name="foundry-engine",
            version=__version__,
            extensions=list(EXTENSIONS),
        )

    def ModelMetadata(self, request, context):
        context.abort(
            grpc.StatusCode.FAILED_PRECONDITION,
            refusal(request.name or ""),
        )

    def ModelInfer(self, request, context):
        context.abort(
            grpc.StatusCode.FAILED_PRECONDITION,
            refusal(request.model_name or ""),
        )

    def ModelStreamInfer(self, request_iterator, context):
        request = next(request_iterator, None)
        name = request.model_name if request is not None else ""
        context.abort(grpc.StatusCode.FAILED_PRECONDITION, refusal(name))
        yield opb.ModelInferResponse()
