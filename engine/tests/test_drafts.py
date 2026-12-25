"""The engine is the ontology agent. Thinking completions stay behind it."""

import json

from foundry_engine.drafts import (
    CONTRACT,
    DRAFT_MAX_TOKENS,
    PROMPT_RESERVE_TOKENS,
    THINKING_CONTEXT_TOKENS,
    THINKING_MAX_TOKENS,
    FoundryAgentServicer,
    _complete_timeout,
    _result,
)
from foundry_engine.generated.ontology_agent.v1 import agent_pb2


class Ctx:
    def abort(self, code, details: str):
        raise AssertionError(details)


def test_thinking_uses_the_model_window():
    assert THINKING_CONTEXT_TOKENS == 262144
    assert PROMPT_RESERVE_TOKENS == 32768
    assert THINKING_MAX_TOKENS == 229376
    assert DRAFT_MAX_TOKENS == THINKING_MAX_TOKENS
    assert _complete_timeout(DRAFT_MAX_TOKENS) >= 600


def test_ingest_of_sources_finishes():
    events = list(
        FoundryAgentServicer().Ingest(
            agent_pb2.IngestRequest(
                request_json=json.dumps(
                    {
                        "request_id": "job-1",
                        "database": "db",
                        "load": "load-1",
                        "sources": [{"id": "people"}],
                    }
                )
            ),
            Ctx(),
        )
    )
    result = json.loads(events[-1].result_json)
    assert result["status"] == "done"
    assert result["report"]["created"]["sweep"] == "swept"
    assert result["report"]["mappings"][0]["rows"] == 0


def test_get_info_names_the_contract():
    info = FoundryAgentServicer().GetInfo(agent_pb2.GetInfoRequest(), Ctx())
    assert info.contract_version == CONTRACT
    assert list(info.providers) == ["openai_compatible"]


def test_turn_asks_thinking_and_returns_a_draft():
    seen = {}

    def complete(prompt):
        seen["prompt"] = prompt
        text = '```ontology\nversion = "draft"\n[types.Person]\ndescription = "A person."\n```\n```mappings\n# none\n```\n'
        return text, 12, 34

    events = list(
        FoundryAgentServicer(complete=complete).Turn(
            agent_pb2.TurnRequest(
                request_json=json.dumps(
                    {"request_id": "gen-1", "input": {"workflow": "Model people."}, "sources": []}
                )
            ),
            Ctx(),
        )
    )
    assert "Model people." in seen["prompt"]
    result = json.loads(events[-1].result_json)
    assert result["status"] == "done"
    assert 'description = "A person."' in result["draft"]["ontology_toml"]
    assert result["usage"]["output"] == 34


def test_a_reply_without_fences_is_a_model_failure():
    result = _result("no fences here", 1, 2)
    assert result["status"]["model_failed"]["reason"] == "malformed"
    assert result["bundle"] is None


def test_prose_around_a_toml_fence_keeps_the_last_draft():
    text = (
        "Here is the plan.\n\n```toml\nversion = \"draft\"\n[types.Old]\ndescription = \"First try.\"\n```\n"
        "Revised.\n\n```toml\nversion = \"draft\"\n[types.AgentTrace]\ndescription = \"A trace.\"\n```\n"
    )
    result = _result(text, 1, 2)
    assert result["status"] == "done"
    assert "[types.AgentTrace]" in result["draft"]["ontology_toml"]
    assert "[types.Old]" not in result["draft"]["ontology_toml"]


def test_bare_toml_is_the_ontology():
    text = '[types.GpuSku]\ndescription = "A GPU."\nprops = { sku = "string" }\nkey = ["sku"]\n'
    result = _result(text, 4, 9)
    assert result["status"] == "done"
    assert "[types.GpuSku]" in result["draft"]["ontology_toml"]
    assert result["draft"]["mappings_toml"].startswith('version = "draft"')


def test_a_schema_object_is_the_two_files():
    text = json.dumps(
        {
            "ontology_toml": '[types.Person]\ndescription = "A person."\n',
            "mappings_toml": "# sources\n",
        }
    )
    result = _result(text, 1, 2)
    assert result["status"] == "done"
    assert result["draft"]["ontology_toml"].startswith('version = "draft"')
    assert "[types.Person]" in result["draft"]["ontology_toml"]


def test_goal_and_sources_follow_the_contract_shape(tmp_path):
    table = tmp_path / "people.jsonl"
    table.write_text('{"name":"Ada"}\n', encoding="utf-8")
    body = {
        "input": {"start": {"workflow": "Model people.", "goals": ["Who works here?"]}},
        "sources": [
            {
                "id": "people",
                "display_name": "People",
                "access": {"file": {"path": "people.jsonl", "format": "jsonl"}},
            }
        ],
    }
    from foundry_engine.drafts import _goal, _sources

    assert "Model people." in _goal(body)
    assert "Who works here?" in _goal(body)
    assert "Ada" in _sources(body, tmp_path)


def test_title_and_ask_use_the_completion():
    def complete(prompt):
        if "title" in prompt:
            return "People at Buena Vista", 3, 4
        return "Ada works here.", 5, 6

    agent = FoundryAgentServicer(complete=complete)
    title = agent.Title(
        agent_pb2.TitleRequest(request_json=json.dumps({"request_id": "g1", "goal": "people"})),
        Ctx(),
    )
    assert json.loads(title.result_json)["outcome"]["text"]["text"] == "People at Buena Vista"
    events = list(
        agent.Ask(
            agent_pb2.AskRequest(request_json=json.dumps({"request_id": "q1", "question": "Who works here?"})),
            Ctx(),
        )
    )
    answer = json.loads(events[-1].result_json)
    assert answer["status"] == "answered"
    assert answer["answer"]["blocks"][0]["para"] == "Ada works here."
