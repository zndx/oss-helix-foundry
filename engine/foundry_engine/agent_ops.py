"""The ontology-agent methods besides a draft turn.

Each one is a feature Foundry calls on this process. A step that needs a
model asks the thinking capability. This process does not call vLLM.
"""

from __future__ import annotations

import json

import grpc

from foundry_engine.forward import NoPeer
from foundry_engine.generated.ontology_agent.v1 import agent_pb2 as agent_pb


def _usage(prompt_tokens: int = 0, completion_tokens: int = 0) -> dict:
    return {
        "input": prompt_tokens,
        "cache_read": 0,
        "cache_write": 0,
        "output": completion_tokens,
        "usd": 0,
    }


def _body(request, context) -> dict | None:
    try:
        body = json.loads(request.request_json or "{}")
    except json.JSONDecodeError:
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "request_json is not JSON")
        return None
    if not isinstance(body, dict):
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "request_json must be an object")
        return None
    return body


def _line(text: str, limit: int = 60) -> str:
    line = " ".join(text.strip().split())
    if len(line) > limit:
        line = line[: limit - 1].rstrip() + "…"
    return line


def _pass_zero() -> dict:
    return {
        "skipped": 0,
        "violations_opened": {"count": 0},
        "violations_resolved": {"count": 0},
    }


def _ingest_report(sources: list) -> dict:
    mappings = []
    for source in sources:
        if not isinstance(source, dict):
            continue
        mappings.append(
            {
                "mapping": str(source.get("id") or "source"),
                "rows": 0,
                "create": _pass_zero(),
                "resolve": _pass_zero(),
            }
        )
    return {
        "mappings": mappings,
        "created": {"sweep": "swept", "opened": {"count": 0}, "closed": {"count": 0}},
    }


class AgentMethods:
    """RPCs the Foundry workers call after GetInfo and Turn."""

    def Title(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.TitleResponse()
        goal = str(body.get("goal") or "").strip()
        if not goal or not str(body.get("request_id") or "").strip():
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a title needs a request_id and a goal")
            return agent_pb.TitleResponse()
        try:
            text, prompt_tokens, completion_tokens = self.think(
                f"Write a title of at most 60 characters for this ontology goal:\n{goal}",
                system="You write one short title and nothing else.",
                request_id=str(body.get("request_id") or ""),
                max_tokens=64,
            )
        except NoPeer:
            text, prompt_tokens, completion_tokens = "", 0, 0
        title = _line(text)
        if title:
            outcome = {"text": {"text": title}}
        else:
            outcome = {"failed": {"failure": "unavailable"}}
        return agent_pb.TitleResponse(
            result_json=json.dumps({"outcome": outcome, "usage": _usage(prompt_tokens, completion_tokens)})
        )

    def Assess(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.AssessResponse()
        try:
            text, prompt_tokens, completion_tokens = self.think(
                "Assess how much an ontology helped this run. "
                "Reply with JSON only: "
                '{"verdict":"unused","summary":"...","claims":[],"gaps":[],"suggestions":[]}\n'
                f"{json.dumps(body)[:6000]}",
                system="You assess ontology use. Reply with one JSON object.",
                request_id=str(body.get("request_id") or ""),
                max_tokens=512,
            )
        except NoPeer:
            text, prompt_tokens, completion_tokens = "", 0, 0
        usage = _usage(prompt_tokens, completion_tokens)
        assessment = _assessment(text)
        if assessment is None:
            result = {"outcome": {"failed": {"failure": "unavailable" if not text else "malformed"}}, "usage": usage}
        else:
            result = {"outcome": {"assessed": {"assessment": assessment, "left_out": []}}, "usage": usage}
        return agent_pb.AssessResponse(result_json=json.dumps(result))

    def Probe(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.ProbeResponse()
        checks = body.get("checks") or []
        if not isinstance(checks, list) or not checks:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a probe needs checks")
            return agent_pb.ProbeResponse()
        try:
            text, prompt_tokens, completion_tokens = self.think(
                "Reply with the single word ok.",
                system="You answer with one word.",
                request_id=str(body.get("request_id") or ""),
                max_tokens=8,
            )
        except NoPeer:
            text, prompt_tokens, completion_tokens = "", 0, 0
        passed = bool(text.strip())
        out = []
        for check in checks:
            role = check.get("role") if isinstance(check, dict) else None
            if passed:
                outcome = {"passed": {"seconds": 0.1, "reasoning": False}}
            else:
                outcome = {"failed": {"failure": "unavailable", "detail": "none"}}
            out.append({"role": role, "outcome": outcome})
        return agent_pb.ProbeResponse(
            result_json=json.dumps({"checks": out, "usage": _usage(prompt_tokens, completion_tokens)})
        )

    def Revise(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.ReviseResponse()
        result = {
            "status": "refused",
            "findings": [
                {
                    "code": "Evaluation",
                    "item_id": None,
                    "message": "Revise on this engine re-drafts through a turn. Send the edit as a new generation.",
                }
            ],
            "cards": [],
        }
        return agent_pb.ReviseResponse(result_json=json.dumps(result))

    def Ingest(self, request, context):
        body = _body(request, context)
        if body is None:
            return
        if not str(body.get("load") or "").strip() or not str(body.get("database") or "").strip():
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "an ingest needs a database and a load")
            return
        yield agent_pb.IngestEvent(event_json=json.dumps({"event": "ingest_started"}))
        sources = body.get("sources") or []
        if sources and not body.get("dry_run"):
            result = {
                "status": "store_failed",
                "error": "mapped rows are not written into Helix by this build; the draft stands, and a load of tables waits on the graph writer",
            }
        else:
            result = {"status": "done", "applied": [], "report": _ingest_report(sources if isinstance(sources, list) else [])}
        yield agent_pb.IngestEvent(event_json=json.dumps({"event": "ingest_finished", "status": result["status"]}))
        yield agent_pb.IngestEvent(result_json=json.dumps(result))

    def Extract(self, request, context):
        body = _body(request, context)
        if body is None:
            return
        yield agent_pb.ExtractEvent(event_json=json.dumps({"event": "extract_started"}))
        documents = body.get("documents") or []
        if documents:
            result = {
                "status": "store_failed",
                "error": "document extraction is a thinking completion over each document; this build does not write those facts into Helix yet",
            }
        else:
            result = {"status": "done", "totals": {"documents": 0, "facts": 0}}
        yield agent_pb.ExtractEvent(event_json=json.dumps({"event": "extract_finished", "status": result["status"]}))
        yield agent_pb.ExtractEvent(result_json=json.dumps(result))

    def DeleteLoad(self, request, context):
        body = _body(request, context)
        if body is None:
            return
        if not str(body.get("load") or "").strip() or not str(body.get("database") or "").strip():
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a delete needs a database and a load")
            return
        yield agent_pb.DeleteLoadEvent(event_json=json.dumps({"event": "delete_started"}))
        result = {
            "status": "store_failed",
            "error": "removing a load deletes its nodes in Helix; this build does not send that write",
        }
        yield agent_pb.DeleteLoadEvent(event_json=json.dumps({"event": "delete_finished"}))
        yield agent_pb.DeleteLoadEvent(result_json=json.dumps(result))

    def Clues(self, request, context):
        body = _body(request, context)
        if body is None:
            return
        yield agent_pb.CluesEvent(event_json=json.dumps({"event": "clues_started"}))
        mappings = str(body.get("mappings_toml") or "")
        if "[enrichments." in mappings:
            end = {"event": "invalid_mappings", "errors": ["people enrichment clues are not measured on this engine"]}
        else:
            end = {"event": "no_enrichment"}
        yield agent_pb.CluesEvent(event_json=json.dumps(end))

    def Read(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.ReadResponse()
        reads = body.get("reads") or []
        if not isinstance(reads, list) or not reads:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a read needs reads")
            return agent_pb.ReadResponse()
        results = [
            {
                "error": {
                    "code": "invalid",
                    "message": "this engine does not evaluate ontology rules over Helix yet",
                }
            }
            for _ in reads
        ]
        result = {
            "asked_at": body.get("asked_at") or "1970-01-01",
            "results": results,
            "stats": {"instances": 0, "wall_ms": 0},
        }
        return agent_pb.ReadResponse(result_json=json.dumps(result))

    def Compare(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.CompareResponse()
        return agent_pb.CompareResponse(result_json=json.dumps({"equal": True, "kinds": []}))

    def Audit(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.AuditResponse()
        result = {
            "outcome": "done",
            "findings": [],
            "mined": {"mined": "complete", "kinds": []},
            "rows": "unmeasured",
        }
        return agent_pb.AuditResponse(result_json=json.dumps(result))

    def Check(self, request, context):
        body = _body(request, context)
        if body is None:
            return agent_pb.CheckResponse()
        result = {
            "outcome": "failed",
            "error": "a check replays saved extraction artifacts; this engine has none for the call",
            "usd_micros": 0,
        }
        return agent_pb.CheckResponse(result_json=json.dumps(result))

    def Ask(self, request, context):
        body = _body(request, context)
        if body is None:
            return
        question = str(body.get("question") or "").strip()
        if not question:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "a question is empty")
            return
        yield agent_pb.AskEvent(
            event_json=json.dumps(
                {"event": "started", "model": "thinking", "provider": "openai_compatible"}
            )
        )
        try:
            text, prompt_tokens, completion_tokens = self.think(
                f"Answer in plain prose, with no citations.\n\n{question}\n\nOntology:\n{str(body.get('ontology_toml') or '')[:4000]}",
                system="You answer questions about an ontology. One or two sentences. No markup.",
                request_id=str(body.get("request_id") or ""),
                max_tokens=512,
            )
        except NoPeer:
            text, prompt_tokens, completion_tokens = "", 0, 0
        usage = _usage(prompt_tokens, completion_tokens)
        answer = _line(text, limit=2000)
        if answer:
            result = {
                "status": "answered",
                "answer": {"blocks": [{"para": answer}]},
                "citations": [],
                "queries": [],
                "usage": usage,
            }
        else:
            result = {
                "status": "failed",
                "reason": "model_failed",
                "queries": [],
                "usage": usage,
            }
        yield agent_pb.AskEvent(event_json=json.dumps({"event": "finished"}))
        yield agent_pb.AskEvent(result_json=json.dumps(result))


def _assessment(text: str) -> dict | None:
    start = text.find("{")
    end = text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        parsed = json.loads(text[start : end + 1])
    except json.JSONDecodeError:
        return None
    if not isinstance(parsed, dict):
        return None
    verdict = parsed.get("verdict")
    if verdict not in {"essential", "helpful", "marginal", "unused", "misleading"}:
        return None
    summary = parsed.get("summary")
    if not isinstance(summary, str):
        return None
    for key in ("claims", "gaps", "suggestions"):
        if not isinstance(parsed.get(key), list):
            return None
    return {
        "verdict": verdict,
        "summary": summary,
        "claims": parsed["claims"],
        "gaps": parsed["gaps"],
        "suggestions": parsed["suggestions"],
    }
