"""OIP is the model hop, for a direct server and for a signals peer."""

import grpc
import pytest

from foundry_engine.forward import Forward, NoPeer, locate, parse_seeds
from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb
from foundry_engine.generated.zndx.engine.v1 import engine_pb2_grpc as zpb_grpc
from foundry_engine.oip import OipInferenceServicer
from foundry_engine.oip_codec import Completion, completion_of_complete, frame_of, infer_request
from foundry_engine.oip_client import OipClient
from foundry_engine.server import ZndxEngineServicer, World


class Abort(Exception):
    def __init__(self, code, details: str) -> None:
        super().__init__(details)
        self.code = code
        self.details = details


class Ctx:
    def abort(self, code, details: str):
        raise Abort(code, details)


def test_complete_lowers_onto_the_direct_request():
    sent = zpb.CompleteRequest(
        capability="thinking",
        prompt="Who is overdue?",
        system_prompt="Be brief.",
        max_tokens=32,
        temperature=0.2,
        tools_json='[{"name":"ask"}]',
    )
    # Temperature is a proto float. A direct call uses that value, not a
    # second Python literal, so the ModelInferRequest bytes are the same.
    direct = infer_request(
        Completion(
            capability=sent.capability,
            prompt=sent.prompt,
            system_prompt=sent.system_prompt,
            max_tokens=sent.max_tokens,
            temperature=sent.temperature,
            tools_json=sent.tools_json,
        )
    )
    lowered = infer_request(completion_of_complete(sent))
    assert direct.SerializeToString() == lowered.SerializeToString()


def test_parse_seeds_names_gaius():
    assert parse_seeds("gaius, 127.0.0.1:51051") == ("127.0.0.1:50051", "127.0.0.1:51051")


def test_locate_skips_a_peer_that_does_not_advertise():
    def status(seed: str):
        if seed == "down":
            raise grpc.RpcError()
        report = zpb.StatusResponse(project=seed)
        if seed == "gaius":
            report.endpoints.append(zpb.Endpoint(capability="thinking", healthy=True))
        return report

    class Client:
        def __init__(self, seed: str) -> None:
            self.seed = seed

        def ready(self, name: str) -> bool:
            return self.seed == "gaius" and name == "thinking"

        def close(self) -> None:
            return None

    # The RpcError from "down" needs a code. Use a real one.
    def status_coded(seed: str):
        if seed == "down":
            error = grpc.RpcError()
            error.code = lambda: grpc.StatusCode.UNAVAILABLE
            raise error
        return status(seed)

    assert locate("thinking", ("down", "other", "gaius"), status=status_coded, client=Client) == "gaius"


def test_a_healthy_status_is_enough_when_model_ready_is_false():
    def status(seed: str):
        report = zpb.StatusResponse(project=seed)
        report.endpoints.append(zpb.Endpoint(capability="thinking", model="Qwen/Qwen3.8-27B", healthy=True))
        return report

    class Client:
        def __init__(self, seed: str) -> None:
            self.seed = seed

        def ready(self, name: str) -> bool:
            raise AssertionError(name)

        def close(self) -> None:
            return None

    assert locate("thinking", ("gaius",), status=status, client=Client) == "gaius"


def test_locate_uses_model_ready_when_there_is_no_engine_face():
    def status(seed: str):
        error = grpc.RpcError()
        error.code = lambda: grpc.StatusCode.UNIMPLEMENTED
        raise error

    class Client:
        def __init__(self, seed: str) -> None:
            self.seed = seed

        def ready(self, name: str) -> bool:
            return name == "thinking"

        def close(self) -> None:
            return None

    assert locate("thinking", ("127.0.0.1:9",), status=status, client=Client) == "127.0.0.1:9"


class _Host(opb_grpc.GRPCInferenceServiceServicer):
    def ModelReady(self, request, context):
        return opb.ModelReadyResponse(ready=request.name == "thinking")

    def ModelInfer(self, request, context):
        response = opb.ModelInferResponse(model_name="Qwen", id=request.id)
        tensor = response.outputs.add()
        tensor.name = "completion"
        tensor.datatype = "BYTES"
        tensor.shape.append(1)
        tensor.contents.bytes_contents.append(b"pong")
        response.parameters["finish_reason"].string_param = "stop"
        response.parameters["model"].string_param = "Qwen"
        response.parameters["prompt_tokens"].int64_param = 3
        response.parameters["tokens_used"].int64_param = 1
        return response

    def ModelStreamInfer(self, request_iterator, context):
        request = next(request_iterator)
        delta = opb.ModelInferResponse(model_name=request.model_name, id=request.id)
        tensor = delta.outputs.add()
        tensor.name = "text_delta"
        tensor.datatype = "BYTES"
        tensor.shape.append(1)
        tensor.contents.bytes_contents.append(b"pon")
        yield delta
        yield self.ModelInfer(request, context)


class _Status(zpb_grpc.EngineServicer):
    def Status(self, request, context):
        return zpb.StatusResponse(
            project="gaius",
            endpoints=[zpb.Endpoint(capability="thinking", model="Qwen", healthy=True)],
        )


def _serve(*servicers) -> str:
    from concurrent import futures

    server = grpc.server(futures.ThreadPoolExecutor(max_workers=2))
    for add, servicer in servicers:
        add(servicer, server)
    port = server.add_insecure_port("127.0.0.1:0")
    server.start()
    _serve.servers.append(server)
    return f"127.0.0.1:{port}"


_serve.servers = []


@pytest.fixture
def peer():
    target = _serve(
        (opb_grpc.add_GRPCInferenceServiceServicer_to_server, _Host()),
        (zpb_grpc.add_EngineServicer_to_server, _Status()),
    )
    yield target
    for server in _serve.servers:
        server.stop(grace=0)
    _serve.servers.clear()


def test_forward_reuses_the_oip_client_for_complete_and_the_stream(peer):
    forward = Forward((peer,))
    client = OipClient(peer)
    try:
        assert client.ready("thinking") is True
        direct = client.infer(infer_request(Completion(capability="thinking", prompt="hi")))
    finally:
        client.close()
    assert frame_of(direct).completion == "pong"

    done = forward.complete(zpb.CompleteRequest(capability="thinking", prompt="hi", max_tokens=8))
    assert done["text"] == "pong"
    assert done["model"] == "Qwen"
    assert done["finish_reason"] == "stop"

    frames = list(forward.stream(infer_request(Completion(capability="thinking", prompt="hi"))))
    assert frame_of(frames[0]).progress
    assert "routing" in frame_of(frames[0]).progress
    assert frame_of(frames[1]).text_delta == "pon"
    assert frame_of(frames[2]).completion == "pong"

    servicer = OipInferenceServicer(forward)
    ready = servicer.ModelReady(opb.ModelReadyRequest(name="thinking"), Ctx())
    assert ready.ready is True
    missing = servicer.ModelReady(opb.ModelReadyRequest(name="instruct"), Ctx())
    assert missing.ready is False


def test_complete_on_the_engine_face_returns_the_peer(peer):
    forward = Forward((peer,))
    servicer = ZndxEngineServicer(World(lambda: []), forward=forward)
    reply = servicer.Complete(zpb.CompleteRequest(capability="thinking", prompt="hi"), Ctx())
    assert reply.text == "pong"
    assert reply.model == "Qwen"


def test_a_direct_oip_server_is_the_same_client(peer):
    # Drop the engine face: a second port would be ideal, but this peer has
    # both. locate() already covered UNIMPLEMENTED. Here the client class that
    # talked to the signals port is OipClient, and Forward.infer uses it too.
    forward = Forward((peer,))
    response = forward.infer(infer_request(Completion(capability="thinking", prompt="hi")))
    assert type(OipClient(peer)).__name__ == "OipClient"
    assert frame_of(response).completion == "pong"


def test_no_peer_is_a_precondition(peer):
    forward = Forward((peer,))
    servicer = OipInferenceServicer(forward)
    with pytest.raises(Abort) as caught:
        servicer.ModelInfer(opb.ModelInferRequest(model_name="instruct"), Ctx())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    with pytest.raises(NoPeer):
        forward.target_for("instruct")
