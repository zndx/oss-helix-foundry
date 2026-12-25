"""Forward a completion to the peer that hosts it.

The hop is OIP either way. A signals peer is chosen with Engine/Status and
then ModelReady. A server that does not speak Engine (direct OIP) is chosen
with ModelReady alone. Both hops call OipClient.
"""

from __future__ import annotations

import time

import grpc

from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb
from foundry_engine.generated.zndx.engine.v1 import engine_pb2_grpc as zpb_grpc
from foundry_engine.oip_client import OipClient
from foundry_engine.oip_codec import completion_of_complete, frame_of, infer_request, progress_frame

# Gaius's lattice port, when a seed is the name "gaius".
GAIUS = "127.0.0.1:50051"


class NoPeer(Exception):
    """No seed hosts this capability. `asked` is who was dialed."""

    def __init__(self, capability: str, asked: tuple[str, ...]) -> None:
        self.capability = capability
        self.asked = asked
        names = ", ".join(asked) if asked else "none"
        super().__init__(f"no peer serves {capability!r}; asked {names}")


def parse_seeds(raw: str) -> tuple[str, ...]:
    """FOUNDRY_ENGINE_FORWARD: host:port list. `gaius` is Gaius's port."""
    out: list[str] = []
    for part in (raw or "").split(","):
        item = part.strip()
        if not item:
            continue
        if item == "gaius":
            item = GAIUS
        out.append(item)
    return tuple(out)


def engine_status(target: str, *, timeout: float = 3.0):
    """zndx.engine.v1.Engine/Status. UNIMPLEMENTED means the port is OIP only."""
    channel = grpc.insecure_channel(target)
    try:
        return zpb_grpc.EngineStub(channel).Status(zpb.StatusRequest(), timeout=timeout)
    finally:
        channel.close()


def locate(capability: str, seeds: tuple[str, ...], *, status=engine_status, client=OipClient) -> str:
    """The first seed that serves `capability`.

    A signals peer is chosen from Engine/Status: a healthy endpoint for the
    capability is enough. Gaius advertises `thinking` that way and answers
    ModelInfer, while ModelReady stays false for the capability name.
    A server with no Engine face is chosen by ModelReady alone.

    `status` and `client` are the seams a test replaces.
    """
    asked: list[str] = []
    for seed in seeds:
        asked.append(seed)
        try:
            report = status(seed)
        except grpc.RpcError as exc:
            if exc.code() != grpc.StatusCode.UNIMPLEMENTED:
                continue
            report = None
        if report is not None:
            if any(endpoint.capability == capability and endpoint.healthy for endpoint in report.endpoints):
                return seed
            continue
        peer = client(seed)
        try:
            if peer.ready(capability):
                return seed
        finally:
            peer.close()
    raise NoPeer(capability, tuple(asked))


class Forward:
    """The model hop. infer and stream both go through OipClient."""

    def __init__(self, seeds: tuple[str, ...]) -> None:
        self.seeds = seeds

    def target_for(self, capability: str) -> str:
        return locate(capability, self.seeds)

    def infer(self, request: opb.ModelInferRequest) -> opb.ModelInferResponse:
        target = self.target_for(request.model_name)
        client = OipClient(target)
        try:
            return client.infer(request)
        finally:
            client.close()

    def stream(self, request: opb.ModelInferRequest):
        target = self.target_for(request.model_name)
        yield progress_frame(request, target)
        client = OipClient(target)
        try:
            yield from client.stream(request)
        finally:
            client.close()

    def complete(self, request):
        """Engine/Complete, lowered onto the same ModelInfer as a direct call."""
        started = time.perf_counter()
        response = self.infer(infer_request(completion_of_complete(request)))
        frame = frame_of(response)
        return {
            "text": frame.completion or frame.text_delta,
            "model": frame.model,
            "prompt_tokens": frame.prompt_tokens,
            "completion_tokens": frame.completion_tokens,
            "latency_ms": (time.perf_counter() - started) * 1000.0,
            "reasoning_content": frame.reasoning,
            "finish_reason": frame.finish_reason or "stop",
        }
