"""Three faces on one port: native, zndx.engine.v1, and OIP.

Foundry hosts no inference model. Complete, Decide, and Remediate refuse.
Status advertises the product capability "ontology" from the component probes,
and nothing a model peer would forward.
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
from collections.abc import Callable
from concurrent import futures

import grpc
from grpc_reflection.v1alpha import reflection

from foundry_engine import __version__
from foundry_engine.cdc import apply_delta
from foundry_engine.components import Component, catalog, product_up
from foundry_engine.config import (
    MODEL_CAPABILITIES,
    PRODUCT_CAPABILITY,
    PROJECT,
    bind_host,
    grpc_port,
)
from foundry_engine.drafts import FoundryAgentServicer
from foundry_engine.forward import Forward, NoPeer, parse_seeds
from foundry_engine.generated.ontology_agent.v1 import agent_pb2 as agent_pb
from foundry_engine.generated.ontology_agent.v1 import agent_pb2_grpc as agent_grpc
from foundry_engine.generated import foundry_engine_pb2 as pb
from foundry_engine.generated import foundry_engine_pb2_grpc as pb_grpc
from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb
from foundry_engine.generated.inference import open_inference_grpc_pb2_grpc as opb_grpc
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb
from foundry_engine.generated.zndx.engine.v1 import engine_pb2_grpc as zpb_grpc
from foundry_engine.generated.zndx.foundry.v1 import foundry_pb2 as fpb
from foundry_engine.generated.zndx.foundry.v1 import foundry_pb2_grpc as fpb_grpc
from foundry_engine.product import product_from_env
from foundry_engine.s2s import (
    announce_all,
    announce_ttl_s,
    local_response,
    local_surfaces,
    remember_announce,
)

log = logging.getLogger("foundry.engine")

NO_MODEL = "foundry hosts no inference model"


def refusal(capability: str) -> str:
    named = capability or "(none)"
    return (
        f"{NO_MODEL}; refused {named!r}. "
        "This engine does not host a model and does not forward Complete."
    )


def build_status(components: list[Component]) -> zpb.StatusResponse:
    up = product_up(components)
    detail = json.dumps(
        {
            "components": [
                {"healthy": item.healthy, "id": item.id, "target": item.target}
                for item in components
            ]
        },
        sort_keys=True,
    )
    endpoint = zpb.Endpoint(
        capability=PRODUCT_CAPABILITY,
        model="",
        healthy=up,
        detail=detail,
    )
    if endpoint.capability in MODEL_CAPABILITIES:
        raise RuntimeError(f"refusing to advertise model capability {endpoint.capability}")
    return zpb.StatusResponse(
        project=PROJECT,
        endpoints=[endpoint],
        total_gpus=0,
        surfaces=local_surfaces(any(item.id == "site" and item.healthy for item in components)),
    )


class World:
    def __init__(self, components_of: Callable[[], list[Component]] | None = None) -> None:
        self._components_of = components_of or catalog

    def components(self) -> list[Component]:
        return self._components_of()

    def status(self) -> zpb.StatusResponse:
        return build_status(self.components())


class FoundryEngineServicer(pb_grpc.FoundryEngineServicer):
    def __init__(self, world: World) -> None:
        self.world = world

    def EngineStatus(self, request, context):
        components = self.world.components()
        capabilities = [PRODUCT_CAPABILITY] if product_up(components) else []
        return pb.EngineStatusReply(
            project=PROJECT,
            version=__version__,
            capabilities=capabilities,
        )

    def ListComponents(self, request, context):
        return pb.ListComponentsReply(
            components=[
                pb.Component(
                    id=item.id,
                    title=item.title,
                    kind=item.kind,
                    target=item.target,
                    healthy=item.healthy,
                    detail=item.detail,
                )
                for item in self.world.components()
            ]
        )

    def ApplyDelta(self, request, context):
        # The caller names the object. The bytes stay in RustFS.
        missing = [
            name
            for name, value in (
                ("tenant_id", request.tenant_id),
                ("load_id", request.load_id),
                ("table", request.table),
                ("bucket", request.bucket),
                ("key", request.key),
            )
            if not value
        ]
        if missing:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "missing " + ", ".join(missing))
        try:
            nodes, edges = apply_delta(
                request.tenant_id,
                request.load_id,
                request.table,
                request.bucket,
                request.key,
            )
        except ValueError as exc:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, str(exc))
        except Exception as exc:
            log.exception("ApplyDelta failed")
            context.abort(grpc.StatusCode.INTERNAL, str(exc))
        return pb.ApplyDeltaReply(nodes_written=nodes, edges_written=edges)


class ZndxEngineServicer(zpb_grpc.EngineServicer):
    def __init__(
        self,
        world: World,
        sleep: Callable[[float], None] | None = None,
        forward: Forward | None = None,
    ) -> None:
        self.world = world
        self._sleep = sleep or time.sleep
        self.forward = forward

    def Complete(self, request, context):
        if self.forward is None:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, refusal(request.capability or ""))
        try:
            done = self.forward.complete(request)
        except NoPeer as exc:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, str(exc))
        return zpb.CompleteResponse(
            text=done["text"],
            model=done["model"],
            prompt_tokens=done["prompt_tokens"],
            completion_tokens=done["completion_tokens"],
            latency_ms=done["latency_ms"],
            reasoning_content=done["reasoning_content"],
            finish_reason=done["finish_reason"],
        )

    def Decide(self, request, context):
        context.abort(
            grpc.StatusCode.UNIMPLEMENTED,
            "Decide is served by the peer whose Status lists decisions; this engine does not host it",
        )

    def Status(self, request, context):
        return self.world.status()

    def Remediate(self, request, context):
        context.abort(
            grpc.StatusCode.UNIMPLEMENTED,
            "foundry does not re-author ontology axioms",
        )

    def Yield(self, request, context):
        return zpb.YieldResponse(
            ok=True,
            process_ended=False,
            restore_started=False,
            message="foundry has no sentinel workloads",
        )

    def ServerQuery(self, request, context):
        return local_response(int(request.kind))

    def RecordLineage(self, request, context):
        context.abort(
            grpc.StatusCode.UNIMPLEMENTED,
            "RecordLineage is the Signals lineage store",
        )

    def WatchWorkload(self, request, context):
        while context.is_active():
            yield zpb.WorkloadProfile(
                phase=zpb.WORKLOAD_PHASE_SETTLED,
                generation=0,
                intents=[],
                settled_at_unix_ms=int(time.time() * 1000),
                detail=f"{NO_MODEL}; intents intentionally empty",
            )
            self._sleep(15)

    def Announce(self, request, context):
        ok, ttl, err = remember_announce(
            project=request.project,
            engine_target=request.engine_target,
            ttl_seconds=int(request.ttl_seconds or 0),
        )
        return zpb.AnnounceAck(accepted=ok, ttl_seconds=ttl, error=err)

    def PutAgendaItem(self, request, context):
        context.abort(
            grpc.StatusCode.UNIMPLEMENTED,
            "PutAgendaItem is served by the engine that holds the Agenda",
        )


def enable_reflection(server: grpc.Server) -> None:
    names = (
        pb.DESCRIPTOR.services_by_name["FoundryEngine"].full_name,
        zpb.DESCRIPTOR.services_by_name["Engine"].full_name,
        fpb.DESCRIPTOR.services_by_name["Foundry"].full_name,
        opb.DESCRIPTOR.services_by_name["GRPCInferenceService"].full_name,
        agent_pb.DESCRIPTOR.services_by_name["Agent"].full_name,
        reflection.SERVICE_NAME,
    )
    reflection.enable_server_reflection(names, server)


def forward_from_env() -> Forward | None:
    """Seeds from FOUNDRY_ENGINE_FORWARD. Empty means this process hosts nothing."""
    seeds = parse_seeds(os.environ.get("FOUNDRY_ENGINE_FORWARD", ""))
    if not seeds:
        return None
    return Forward(seeds)


def build_server(world: World | None = None, forward: Forward | None = None) -> grpc.Server:
    world = world or World()
    if forward is None:
        forward = forward_from_env()
    server = grpc.server(futures.ThreadPoolExecutor(max_workers=8))
    pb_grpc.add_FoundryEngineServicer_to_server(FoundryEngineServicer(world), server)
    zpb_grpc.add_EngineServicer_to_server(ZndxEngineServicer(world, forward=forward), server)
    fpb_grpc.add_FoundryServicer_to_server(product_from_env(), server)
    # Late import: oip reads refusal from this module.
    from foundry_engine.oip import OipInferenceServicer

    opb_grpc.add_GRPCInferenceServiceServicer_to_server(OipInferenceServicer(forward), server)
    agent_grpc.add_AgentServicer_to_server(FoundryAgentServicer(forward), server)
    enable_reflection(server)
    return server


def _announce_loop(port: int, stop: threading.Event) -> None:
    """Repeat Announce the way Metabase does: directory and federation peers."""
    while not stop.is_set():
        try:
            healthy = any(item.id == "site" and item.healthy for item in catalog())
        except Exception:
            log.exception("site probe failed before Announce")
            healthy = False
        announce_all(port, healthy=healthy)
        stop.wait(max(15, announce_ttl_s() // 3))


def serve() -> None:
    host = bind_host()
    port = grpc_port()
    server = build_server()
    bound = server.add_insecure_port(f"{host}:{port}")
    if bound == 0:
        raise SystemExit(f"could not bind {host}:{port}")
    server.start()
    log.info(
        "foundry engine serving on %s:%s project=%s services=foundry.engine,zndx.engine.v1,inference,ontology_agent",
        host,
        bound,
        PROJECT,
    )
    stop = threading.Event()
    threading.Thread(
        target=_announce_loop,
        args=(bound, stop),
        name="foundry-announce",
        daemon=True,
    ).start()
    try:
        server.wait_for_termination()
    except KeyboardInterrupt:
        stop.set()
        server.stop(grace=3)
