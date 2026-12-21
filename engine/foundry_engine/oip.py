"""KServe Open Inference Protocol face.

The engine hosts no model. With no forward seeds, inference refuses.
With seeds, ModelInfer and ModelStreamInfer are forwarded through OipClient,
the same client a direct OIP caller uses. The first stream frame says where
the call went; the peer's frames follow unchanged.
"""

from __future__ import annotations

import grpc

from foundry_engine import __version__
from foundry_engine.forward import NoPeer
from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc
from foundry_engine.server import refusal

EXTENSIONS = (
    "zndx.engine.v1.Engine",
    "foundry.engine.FoundryEngine",
    "zndx.foundry.v1.Foundry",
)


class OipInferenceServicer(opb_grpc.GRPCInferenceServiceServicer):
    def __init__(self, forward=None) -> None:
        self.forward = forward

    def ServerLive(self, request, context):
        return opb.ServerLiveResponse(live=True)

    def ServerReady(self, request, context):
        return opb.ServerReadyResponse(ready=True)

    def ModelReady(self, request, context):
        if self.forward is None:
            return opb.ModelReadyResponse(ready=False)
        try:
            self.forward.target_for(request.name or "")
        except NoPeer:
            return opb.ModelReadyResponse(ready=False)
        return opb.ModelReadyResponse(ready=True)

    def ServerMetadata(self, request, context):
        return opb.ServerMetadataResponse(
            name="foundry-engine",
            version=__version__,
            extensions=list(EXTENSIONS),
        )

    def ModelMetadata(self, request, context):
        if self.forward is None:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, refusal(request.name or ""))
        tensor = opb.ModelMetadataResponse.TensorMetadata
        return opb.ModelMetadataResponse(
            name=request.name,
            versions=["v1"],
            platform="zndx-forward",
            inputs=[
                tensor(name="prompt", datatype="BYTES", shape=[1]),
                tensor(name="system_prompt", datatype="BYTES", shape=[1]),
            ],
            outputs=[
                tensor(name="text_delta", datatype="BYTES", shape=[1]),
                tensor(name="completion", datatype="BYTES", shape=[1]),
                tensor(name="reasoning_content", datatype="BYTES", shape=[1]),
            ],
        )

    def ModelInfer(self, request, context):
        if self.forward is None:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, refusal(request.model_name or ""))
        try:
            return self.forward.infer(request)
        except NoPeer as exc:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, str(exc))

    def ModelStreamInfer(self, request_iterator, context):
        request = next(request_iterator, None)
        if request is None:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a stream needs a request")
            return
        if self.forward is None:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, refusal(request.model_name or ""))
            return
        try:
            yield from self.forward.stream(request)
        except NoPeer as exc:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, str(exc))
            return
        except grpc.RpcError as exc:
            context.abort(exc.code(), exc.details() or "the hosting peer refused the stream")
            return
