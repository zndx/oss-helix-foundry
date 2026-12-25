"""ontology_agent.v1.Agent on this engine.

Foundry dials only this process. A turn asks the Gaius engine for one
thinking completion. Only Gaius calls vLLM. This process does not.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import grpc

from foundry_engine.agent_ops import AgentMethods
from foundry_engine.forward import NoPeer
from foundry_engine.generated.ontology_agent.v1 import agent_pb2 as agent_pb
from foundry_engine.generated.ontology_agent.v1 import agent_pb2_grpc as agent_grpc
from foundry_engine.oip_codec import Completion, frame_of, infer_request

CONTRACT = "4.38.0"
CAPABILITY = "thinking"
WORK_DIR = os.environ.get("FOUNDRY_AGENT_WORKDIR", "/tmp/foundry-agent")


def _usage(prompt_tokens: int = 0, completion_tokens: int = 0) -> dict:
    return {
        "input": prompt_tokens,
        "cache_read": 0,
        "cache_write": 0,
        "output": completion_tokens,
        "usd": 0,
    }


def _fenced(text: str, name: str) -> str:
    marker = f"```{name}"
    start = text.find(marker)
    if start < 0:
        return ""
    rest = text[start + len(marker) :]
    if rest.startswith("\n"):
        rest = rest[1:]
    end = rest.find("```")
    if end < 0:
        return ""
    return rest[:end].strip()


def _clip(work: Path, relative: str, limit: int = 4000) -> str:
    if not relative or relative.startswith("/") or ".." in Path(relative).parts:
        return ""
    path = (work / relative).resolve()
    root = work.resolve()
    if root not in path.parents and path != root:
        return ""
    if not path.is_file():
        return ""
    return path.read_text(encoding="utf-8", errors="replace")[:limit]


def _start(body: dict) -> dict:
    """The Start object, whether the request wraps it as the contract does."""
    incoming = body.get("input") or {}
    if not isinstance(incoming, dict):
        return {}
    start = incoming.get("start")
    if isinstance(start, dict):
        return start
    return incoming


def _goal(body: dict) -> str:
    start = _start(body)
    parts = []
    workflow = start.get("workflow")
    if isinstance(workflow, str) and workflow.strip():
        parts.append(workflow.strip())
    goals = start.get("goals")
    if isinstance(goals, list):
        parts.extend(str(item).strip() for item in goals if str(item).strip())
    return "\n".join(parts)


def _paths(source: dict) -> list[str]:
    found: list[str] = []
    access = source.get("access")
    if isinstance(access, dict):
        file = access.get("file")
        if isinstance(file, dict) and file.get("path"):
            found.append(str(file["path"]))
        documents = access.get("documents")
        files = documents.get("files") if isinstance(documents, dict) else None
        if isinstance(files, list):
            for item in files:
                if isinstance(item, dict) and item.get("path"):
                    found.append(str(item["path"]))
    if source.get("path"):
        found.append(str(source["path"]))
    return found


def _sources(body: dict, work: Path) -> str:
    lines = []
    for source in body.get("sources") or []:
        if not isinstance(source, dict):
            continue
        name = source.get("display_name") or source.get("id") or "source"
        lines.append(f"Source {name} ({source.get('id', '')})")
        for relative in _paths(source):
            text = _clip(work, relative)
            if text:
                lines.append(text)
    return "\n".join(lines)[:12000]


def _prompt(body: dict, work: Path) -> str:
    return (
        "Draft a Foundry ontology for this goal.\n\n"
        f"{_goal(body)}\n\n"
        f"{_sources(body, work)}\n\n"
        "Reply with exactly two fenced blocks and nothing else.\n"
        "```ontology\n"
        'version = "draft"\n'
        "[types.Person]\n"
        'description = "A person."\n'
        'props = { name = "string" }\n'
        'key = ["name"]\n'
        "[links.Person__works_at]\n"
        'description = "A person works at a company."\n'
        'from = "Person"\n'
        'to = "Company"\n'
        'cardinality = "many"\n'
        "```\n"
        "```mappings\n"
        'version = "draft"\n'
        "# how each source fills the types\n"
        "```\n"
    )


def _complete(
    forward,
    prompt: str,
    request_id: str,
    system: str,
    max_tokens: int = 4096,
) -> tuple[str, int, int]:
    if forward is None:
        raise NoPeer(CAPABILITY, ())
    response = forward.infer(
        infer_request(
            Completion(
                capability=CAPABILITY,
                system_prompt=system,
                prompt=prompt,
                max_tokens=max_tokens,
                request_id=request_id,
            )
        )
    )
    frame = frame_of(response)
    return frame.completion or frame.text_delta, frame.prompt_tokens, frame.completion_tokens


def _failed(reason: str, prompt_tokens: int = 0, completion_tokens: int = 0) -> dict:
    return {
        "status": {"model_failed": {"reason": reason}},
        "state": {"engine": "foundry"},
        "summary": None,
        "bundle": None,
        "draft": {
            "ontology_toml": "",
            "mappings_toml": "",
            "draft": {"rev": 0, "questions": []},
        },
        "usage": _usage(prompt_tokens, completion_tokens),
    }


def _result(text: str, prompt_tokens: int, completion_tokens: int, *, reason: str = "malformed") -> dict:
    ontology = _fenced(text, "ontology")
    mappings = _fenced(text, "mappings")
    if not ontology or not mappings or "version" not in ontology:
        return _failed(reason, prompt_tokens, completion_tokens)
    return {
        "status": "done",
        "state": {"engine": "foundry", "rev": 1},
        "summary": "Drafted from the thinking capability.",
        "bundle": None,
        "rules": {"count": 0, "evaluated": 0},
        "usage": _usage(prompt_tokens, completion_tokens),
        "draft": {
            "ontology_toml": ontology,
            "mappings_toml": mappings,
            "draft": {"rev": 1, "questions": []},
        },
    }


class FoundryAgentServicer(AgentMethods, agent_grpc.AgentServicer):
    def __init__(self, forward=None, work_dir: str = WORK_DIR, complete=None) -> None:
        self.forward = forward
        self.work_dir = work_dir
        self._complete = complete

    def think(self, prompt: str, *, system: str, request_id: str, max_tokens: int = 4096) -> tuple[str, int, int]:
        if self._complete is not None:
            return self._complete(prompt)
        return _complete(self.forward, prompt, request_id, system, max_tokens)

    def GetInfo(self, request, context):
        return agent_pb.GetInfoResponse(
            contract_version=CONTRACT,
            prompt_version="foundry-engine-1",
            tools_version="foundry-engine",
            build="foundry-engine",
            providers=["openai_compatible"],
            private_model_hosts=True,
        )

    def Turn(self, request, context):
        try:
            body = json.loads(request.request_json or "{}")
        except json.JSONDecodeError:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "request_json is not JSON")
            return
        if not isinstance(body, dict):
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "request_json must be an object")
            return
        request_id = str(body.get("request_id") or "")
        started = json.dumps(
            {
                "event": "turn_started",
                "contract": CONTRACT,
                "model": {"provider": "openai_compatible", "name": CAPABILITY},
            }
        )
        yield agent_pb.TurnEvent(event_json=started)
        try:
            text, prompt_tokens, completion_tokens = self.think(
                _prompt(body, Path(self.work_dir)),
                system="You draft Foundry ontologies. You answer only with the two requested fences.",
                request_id=request_id,
            )
            result = _result(text, prompt_tokens, completion_tokens)
        except NoPeer:
            result = _failed("unavailable")
        status = result["status"] if isinstance(result["status"], str) else "model_failed"
        yield agent_pb.TurnEvent(event_json=json.dumps({"event": "turn_finished", "status": status}))
        yield agent_pb.TurnEvent(result_json=json.dumps(result))
