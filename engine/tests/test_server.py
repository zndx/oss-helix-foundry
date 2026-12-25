import grpc
import pytest
from grpc_reflection.v1alpha import reflection_pb2, reflection_pb2_grpc

from foundry_engine.components import Component
from foundry_engine.config import MODEL_CAPABILITIES, PRODUCT_CAPABILITY, PROJECT
from foundry_engine.generated import foundry_engine_pb2 as pb
from foundry_engine.generated import foundry_engine_pb2_grpc as pb_grpc
from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb
from foundry_engine.generated.zndx.engine.v1 import engine_pb2_grpc as zpb_grpc
from foundry_engine.oip import OipInferenceServicer
from foundry_engine.s2s import clear_announced
from foundry_engine.server import (
    FoundryEngineServicer,
    World,
    ZndxEngineServicer,
    build_server,
    build_status,
    refusal,
)


class Abort(Exception):
    def __init__(self, code, details: str) -> None:
        super().__init__(details)
        self.code = code
        self.details = details


class Ctx:
    def __init__(self, active: int = 1) -> None:
        self._left = active

    def abort(self, code, details: str):
        raise Abort(code, details)

    def is_active(self) -> bool:
        self._left -= 1
        return self._left >= 0


def _components(up: bool) -> list[Component]:
    return [
        Component("site", "Site", "ui", "http://site.test", up, "HTTP 200" if up else "not answering"),
        Component("api", "API", "api", "http://api.test", up, "HTTP 401" if up else "not answering"),
        Component("ontology-agent", "Ontology agent", "agent", "", False, "not configured"),
        Component("founder", "Founder", "assistant", "http://api.test", up, "Served by the API."),
    ]


def test_status_advertises_ontology_and_no_model(monkeypatch):
    monkeypatch.delenv("FOUNDRY_PRIMARY_UI", raising=False)
    monkeypatch.delenv("FOUNDRY_ORIGIN", raising=False)
    monkeypatch.delenv("FOUNDRY_ADVERTISE_HOST", raising=False)
    resp = build_status(_components(True))
    assert resp.project == PROJECT
    assert resp.total_gpus == 0
    assert len(resp.endpoints) == 1
    endpoint = resp.endpoints[0]
    assert endpoint.capability == PRODUCT_CAPABILITY
    assert endpoint.capability not in MODEL_CAPABILITIES
    assert endpoint.model == ""
    assert endpoint.healthy is True
    assert "password" not in endpoint.detail
    assert "token" not in endpoint.detail
    assert "secret" not in endpoint.detail
    assert '"id": "founder"' in endpoint.detail
    down = build_status(_components(False))
    assert down.endpoints[0].healthy is False


def test_apply_delta_refuses_a_notice_without_a_key():
    world = World(lambda: _components(True))
    native = FoundryEngineServicer(world)
    with pytest.raises(Abort) as caught:
        native.ApplyDelta(pb.ApplyDeltaRequest(tenant_id="t", load_id="l", table="inventory", bucket="b"), Ctx())
    assert "key" in caught.value.details


def test_native_status_and_components():
    world = World(lambda: _components(True))
    native = FoundryEngineServicer(world)
    status = native.EngineStatus(pb.EngineStatusRequest(), Ctx())
    assert status.project == PROJECT
    assert list(status.capabilities) == [PRODUCT_CAPABILITY]
    listed = native.ListComponents(pb.ListComponentsRequest(), Ctx())
    assert [item.id for item in listed.components] == [
        "site",
        "api",
        "ontology-agent",
        "founder",
    ]


def test_complete_and_decide_refuse():
    servicer = ZndxEngineServicer(World(lambda: _components(False)))
    with pytest.raises(Abort) as caught:
        servicer.Complete(zpb.CompleteRequest(capability="thinking"), Ctx())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert "thinking" in caught.value.details
    assert "does not forward" in caught.value.details
    with pytest.raises(Abort) as caught:
        servicer.Decide(zpb.DecideRequest(), Ctx())
    assert caught.value.code == grpc.StatusCode.UNIMPLEMENTED


def test_yield_and_workload_are_empty():
    servicer = ZndxEngineServicer(World(lambda: _components(False)), sleep=lambda _seconds: None)
    answer = servicer.Yield(zpb.YieldRequest(workload_id="nope"), Ctx())
    assert answer.ok is True
    assert answer.process_ended is False
    profiles = list(servicer.WatchWorkload(zpb.WatchWorkloadRequest(), Ctx(active=1)))
    assert len(profiles) == 1
    assert profiles[0].phase == zpb.WORKLOAD_PHASE_SETTLED
    assert list(profiles[0].intents) == []


def test_stream_refuses():
    stream = OipInferenceServicer().ModelStreamInfer(
        iter([opb.ModelInferRequest(model_name="thinking")]),
        Ctx(),
    )
    with pytest.raises(Abort) as caught:
        next(stream)
    assert caught.value.details == refusal("thinking")


def test_announce_is_visible_to_server_query(monkeypatch):
    clear_announced()
    monkeypatch.setattr("foundry_engine.s2s._machine_host", lambda: "")
    monkeypatch.delenv("FOUNDRY_ADVERTISE_HOST", raising=False)
    monkeypatch.delenv("FOUNDRY_ENGINE_PEERS", raising=False)
    servicer = ZndxEngineServicer(World(lambda: _components(False)))
    ack = servicer.Announce(
        zpb.PeerAnnounce(project="gaius", engine_target="127.0.0.1:50051", ttl_seconds=90),
        Ctx(),
    )
    assert ack.accepted is True
    resp = servicer.ServerQuery(
        zpb.ServerQueryRequest(kind=zpb.SERVER_QUERY_KIND_PEERS),
        Ctx(),
    )
    assert [(peer.project, peer.target) for peer in resp.peers] == [
        ("gaius", "127.0.0.1:50051"),
    ]
    clear_announced()


def test_oip_is_live_and_infers_nothing():
    servicer = OipInferenceServicer()
    assert servicer.ServerLive(opb.ServerLiveRequest(), Ctx()).live is True
    assert servicer.ServerReady(opb.ServerReadyRequest(), Ctx()).ready is True
    assert servicer.ModelReady(opb.ModelReadyRequest(name="thinking"), Ctx()).ready is False
    meta = servicer.ServerMetadata(opb.ServerMetadataRequest(), Ctx())
    assert "zndx.engine.v1.Engine" in meta.extensions
    assert "foundry.engine.FoundryEngine" in meta.extensions
    assert "zndx.foundry.v1.Foundry" in meta.extensions
    with pytest.raises(Abort) as caught:
        servicer.ModelInfer(opb.ModelInferRequest(model_name="instruct"), Ctx())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert caught.value.details == refusal("instruct")


def test_reflection_lists_the_three_faces():
    server = build_server(World(lambda: _components(True)))
    port = server.add_insecure_port("127.0.0.1:0")
    server.start()
    try:
        channel = grpc.insecure_channel(f"127.0.0.1:{port}")
        reflector = reflection_pb2_grpc.ServerReflectionStub(channel)
        replies = list(
            reflector.ServerReflectionInfo(
                iter([reflection_pb2.ServerReflectionRequest(list_services="")])
            )
        )
        names = {item.name for reply in replies for item in reply.list_services_response.service}
        assert "zndx.engine.v1.Engine" in names
        assert "foundry.engine.FoundryEngine" in names
        assert "zndx.foundry.v1.Foundry" in names
        assert "inference.GRPCInferenceService" in names
        assert "ontology_agent.v1.Agent" in names
        status = zpb_grpc.EngineStub(channel).Status(zpb.StatusRequest(), timeout=3)
        assert status.project == PROJECT
        assert status.endpoints[0].capability == PRODUCT_CAPABILITY
        listed = pb_grpc.FoundryEngineStub(channel).ListComponents(
            pb.ListComponentsRequest(), timeout=3
        )
        assert listed.components[0].id == "site"
        ready = opb_grpc.GRPCInferenceServiceStub(channel).ModelReady(
            opb.ModelReadyRequest(name="thinking"), timeout=3
        )
        assert ready.ready is False
        channel.close()
    finally:
        server.stop(grace=0)
