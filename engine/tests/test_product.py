"""zndx.foundry.v1. The home workspace is vista / Buena Vista."""

import json

import grpc
import pytest

from foundry_engine.generated.zndx.foundry.v1 import foundry_pb2 as fpb
from foundry_engine.product import (
    HOME_NAME,
    HOME_SLUG,
    Book,
    FoundryProductServicer,
    LocalApi,
)


class Abort(Exception):
    def __init__(self, code, details: str) -> None:
        super().__init__(details)
        self.code = code
        self.details = details


class Ctx:
    def abort(self, code, details: str):
        raise Abort(code, details)

    def invocation_metadata(self):
        return ()


class MetaCtx(Ctx):
    def __init__(self, meta=()):
        self._meta = tuple(meta)

    def invocation_metadata(self):
        return self._meta


def _hardware():
    return MetaCtx((("x-signals-project", "signals-hardware"),))


def _signals():
    return MetaCtx((("x-signals-project", "signals"),))


def test_home_workspace_is_buena_vista():
    servicer = FoundryProductServicer()
    home = servicer.GetWorkspace(fpb.GetWorkspaceRequest(), Ctx())
    assert home.slug == HOME_SLUG == "vista"
    assert home.display_name == HOME_NAME == "Buena Vista"
    assert home.status == "active"
    listed = servicer.ListWorkspaces(fpb.ListWorkspacesRequest(), Ctx())
    assert [row.slug for row in listed.workspaces] == ["vista"]


def test_a_join_is_still_there_after_a_restart(tmp_path):
    path = str(tmp_path / "foundry-members.json")
    first = FoundryProductServicer(Book(path))
    first.JoinWorkspace(fpb.JoinWorkspaceRequest(), _hardware())
    second = FoundryProductServicer(Book(path))
    listed = second.ListMembers(fpb.ListMembersRequest(), Ctx())
    assert [row.project for row in listed.members] == ["signals-hardware"]


def test_unknown_facility_is_not_found():
    servicer = FoundryProductServicer()
    with pytest.raises(Abort) as caught:
        servicer.GetWorkspace(fpb.GetWorkspaceRequest(slug="elko"), Ctx())
    assert caught.value.code == grpc.StatusCode.NOT_FOUND
    assert "elko" in caught.value.details


def test_hardware_and_signals_join_buena_vista():
    servicer = FoundryProductServicer()
    hardware = servicer.JoinWorkspace(fpb.JoinWorkspaceRequest(), _hardware())
    signals = servicer.JoinWorkspace(fpb.JoinWorkspaceRequest(workspace_slug="vista"), _signals())
    again = servicer.JoinWorkspace(fpb.JoinWorkspaceRequest(), _hardware())
    assert hardware.project == "signals-hardware"
    assert hardware.workspace_slug == "vista"
    assert hardware.status == "active"
    assert signals.project == "signals"
    assert again.project == "signals-hardware"
    listed = servicer.ListMembers(fpb.ListMembersRequest(), Ctx())
    assert [row.project for row in listed.members] == ["signals-hardware", "signals"]


def test_only_the_signals_instance_creates_a_facility_workspace():
    servicer = FoundryProductServicer()
    with pytest.raises(Abort) as caught:
        servicer.CreateWorkspace(
            fpb.CreateWorkspaceRequest(slug="willcox", display_name="Willcox"),
            _hardware(),
        )
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert "join the existing one" in caught.value.details
    made = servicer.CreateWorkspace(
        fpb.CreateWorkspaceRequest(slug="willcox", display_name="Willcox"),
        _signals(),
    )
    assert made.slug == "willcox"
    assert made.display_name == "Willcox"
    archived = servicer.ArchiveWorkspace(fpb.ArchiveWorkspaceRequest(slug="willcox"), _signals())
    assert archived.status == "archived"
    with pytest.raises(Abort) as caught:
        servicer.JoinWorkspace(fpb.JoinWorkspaceRequest(workspace_slug="willcox"), _hardware())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION


def test_create_requires_the_calling_project():
    servicer = FoundryProductServicer()
    with pytest.raises(Abort) as caught:
        servicer.CreateWorkspace(
            fpb.CreateWorkspaceRequest(slug="elko", display_name="Elko"),
            Ctx(),
        )
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert "x-signals-project" in caught.value.details


def test_taken_slug_is_already_exists():
    servicer = FoundryProductServicer()
    with pytest.raises(Abort) as caught:
        servicer.CreateWorkspace(
            fpb.CreateWorkspaceRequest(slug="vista", display_name="Buena Vista"),
            _signals(),
        )
    assert caught.value.code == grpc.StatusCode.ALREADY_EXISTS


def test_graph_calls_stay_on_this_engine():
    seen = {}

    class _Resp:
        status = 200

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def read(self):
            return b'{"ok":true}'

    def opener(req, timeout=0):
        seen["url"] = req.full_url
        seen["auth"] = req.get_header("Authorization")
        seen["body"] = req.data
        return _Resp()

    api = LocalApi("http://127.0.0.1:8082", "local-token", opener=opener)
    book = Book()
    book.remember_id("vista", "ws_vista")
    servicer = FoundryProductServicer(book, api)
    answer = servicer.ReadGraph(
        fpb.ReadGraphRequest(
            workspace_slug="vista",
            ontology_id="ont",
            load_id="load",
            body_json='{"reads":[]}',
        ),
        Ctx(),
    )
    assert json.loads(answer.body_json) == {"ok": True}
    assert seen["url"].endswith("/v1/workspaces/ws_vista/foundry/ontologies/ont/loads/load:read")
    assert seen["auth"] == "Bearer local-token"
    written = servicer.WriteGraph(
        fpb.WriteGraphRequest(ontology_id="ont", body_json="{}"),
        _hardware(),
    )
    assert json.loads(written.body_json) == {"ok": True}
    assert seen["url"].endswith("/v1/workspaces/ws_vista/foundry/ontologies/ont/loads")


def test_startup_copies_the_directory_id():
    class _Resp:
        status = 200

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def read(self):
            return b'{"workspaces":[{"id":"ws_vista","slug":"vista","displayName":"Buena Vista"}]}'

    api = LocalApi("http://127.0.0.1:8082", "local-token", opener=lambda req, timeout=0: _Resp())
    book = Book()
    servicer = FoundryProductServicer(book, api)
    from foundry_engine.product import _remember_directory_ids

    _remember_directory_ids(servicer)
    assert book.get("vista").id == "ws_vista"


def test_trace_search_stays_on_the_engine_and_refuses_other_projects(monkeypatch):
    seen = {}

    def fake_search(helix, query, *, project="gaius"):
        seen["query"] = query
        seen["project"] = project
        return [{"tx_id": "tx-1", "text": "A pattern thought", "thought_type": "pattern", "project": "gaius"}]

    monkeypatch.setattr("foundry_engine.trace_load.search_traces", fake_search)
    servicer = FoundryProductServicer()
    answer = servicer.ReadGraph(
        fpb.ReadGraphRequest(body_json='{"op":"search_traces","query":"pattern thought"}'),
        MetaCtx((("x-signals-project", "gaius"),)),
    )
    body = json.loads(answer.body_json)
    assert body["hits"][0]["tx_id"] == "tx-1"
    assert seen == {"query": "pattern thought", "project": "gaius"}
    with pytest.raises(Abort) as caught:
        servicer.ReadGraph(
            fpb.ReadGraphRequest(body_json='{"op":"search_traces","query":"pattern"}'),
            MetaCtx((("x-signals-project", "signals"),)),
        )
    assert caught.value.code == grpc.StatusCode.PERMISSION_DENIED


def test_graph_without_the_api_refuses():
    servicer = FoundryProductServicer()
    with pytest.raises(Abort) as caught:
        servicer.ReadGraph(
            fpb.ReadGraphRequest(ontology_id="ont", load_id="load", body_json="{}"),
            Ctx(),
        )
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
    assert "api is not configured" in caught.value.details


def test_write_requires_the_calling_project():
    book = Book()
    book.remember_id("vista", "ws_vista")
    servicer = FoundryProductServicer(book, LocalApi("http://api.test", "t", opener=lambda *a, **k: None))
    with pytest.raises(Abort) as caught:
        servicer.WriteGraph(fpb.WriteGraphRequest(ontology_id="ont", body_json="{}"), Ctx())
    assert caught.value.code == grpc.StatusCode.FAILED_PRECONDITION
