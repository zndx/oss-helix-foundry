"""A draft dials this engine. The engine does not draft and does not call vLLM."""

import grpc
import pytest

from foundry_engine.drafts import NOT_A_DRAFT, DraftGapServicer
from foundry_engine.generated.ontology_agent.v1 import agent_pb2


class Abort(Exception):
    def __init__(self, code, details: str) -> None:
        super().__init__(details)
        self.code = code
        self.details = details


class Ctx:
    def abort(self, code, details: str):
        raise Abort(code, details)


def test_get_info_names_the_thinking_hop():
    with pytest.raises(Abort) as caught:
        DraftGapServicer().GetInfo(agent_pb2.GetInfoRequest(), Ctx())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert "thinking" in caught.value.details
    assert "vLLM" in caught.value.details
    assert caught.value.details == NOT_A_DRAFT
