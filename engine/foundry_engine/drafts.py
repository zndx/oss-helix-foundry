"""The ontology-agent service on this engine.

Foundry dials only this process. A draft is not a completion: this engine
does not implement the ontology agent's turn, and it does not forward that
service to Gaius. Completions are the other face, ModelStreamInfer, which
forwards the thinking capability to the Gaius engine. Only Gaius calls vLLM.
"""

from __future__ import annotations

import grpc

from foundry_engine.generated.ontology_agent.v1 import agent_pb2_grpc as agent_grpc

NOT_A_DRAFT = (
    "Foundry called its local engine. This engine does not draft ontologies. "
    "It forwards the thinking capability to the Gaius engine, and only that engine calls vLLM."
)


class DraftGapServicer(agent_grpc.AgentServicer):
    def GetInfo(self, request, context):
        context.abort(grpc.StatusCode.FAILED_PRECONDITION, NOT_A_DRAFT)

    def Turn(self, request, context):
        context.abort(grpc.StatusCode.FAILED_PRECONDITION, NOT_A_DRAFT)
        return iter(())
