"""One client for inference.GRPCInferenceService.

A direct OIP server and a signals peer's OIP face are the same service, so
this class dials either. Nothing here knows which one it reached.
"""

from __future__ import annotations

import grpc

from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc


class OipClient:
    """ModelReady, ModelInfer and ModelStreamInfer on one target."""

    def __init__(self, target: str, *, channel: grpc.Channel | None = None) -> None:
        self.target = target
        self._own = channel is None
        self._channel = channel or grpc.insecure_channel(target)
        self._stub = opb_grpc.GRPCInferenceServiceStub(self._channel)

    def close(self) -> None:
        if self._own:
            self._channel.close()

    def ready(self, name: str, *, timeout: float = 3.0) -> bool:
        try:
            reply = self._stub.ModelReady(opb.ModelReadyRequest(name=name), timeout=timeout)
        except grpc.RpcError:
            return False
        return bool(reply.ready)

    def infer(self, request: opb.ModelInferRequest, *, timeout: float = 120.0) -> opb.ModelInferResponse:
        return self._stub.ModelInfer(request, timeout=timeout)

    def stream(self, request: opb.ModelInferRequest, *, timeout: float = 120.0):
        """One request, then the peer's frames. The caller does not send a second."""
        return self._stub.ModelStreamInfer(iter([request]), timeout=timeout)
