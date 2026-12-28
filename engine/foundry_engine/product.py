"""zndx.foundry.v1.Foundry on the lattice port.

The engine is the only server. Peers dial this process. Helix and the
Foundry token stay here. A workspace is a facility: slug vista, display
name Buena Vista, on this box.
"""

from __future__ import annotations

import json
import os
import re
import threading
import urllib.error
import urllib.request

import grpc

from foundry_engine.generated.zndx.foundry.v1 import foundry_pb2 as fpb
from foundry_engine.generated.zndx.foundry.v1 import foundry_pb2_grpc as fpb_grpc

HOME_SLUG = "vista"
HOME_NAME = "Buena Vista"
PROJECT_META = "x-signals-project"
# The Signals instance commissioned with a facility. Other projects join.
SIGNALS_PROJECT = "signals"
ACTIVE = "active"
ARCHIVED = "archived"

_SLUG = re.compile(r"^[a-z][a-z0-9-]{0,62}$")


class Workspace:
    def __init__(self, slug: str, display_name: str, status: str = ACTIVE, id: str = "") -> None:
        self.slug = slug
        self.display_name = display_name
        self.status = status
        self.id = id

    def message(self) -> fpb.Workspace:
        return fpb.Workspace(
            id=self.id,
            slug=self.slug,
            display_name=self.display_name,
            status=self.status,
        )


class Book:
    """The facilities this peer aligns with Foundry workspaces."""

    def __init__(self, members_path: str = "") -> None:
        self._lock = threading.Lock()
        self._rows = {HOME_SLUG: Workspace(HOME_SLUG, HOME_NAME)}
        self._members: dict[str, list[str]] = {}
        self._members_path = members_path
        self.sources: list[fpb.Source] = []
        self._load_members()

    def get(self, slug: str) -> Workspace | None:
        with self._lock:
            row = self._rows.get(slug)
            return None if row is None else Workspace(row.slug, row.display_name, row.status, row.id)

    def home(self) -> Workspace:
        found = self.get(HOME_SLUG)
        if found is None:
            raise RuntimeError("the home workspace is missing")
        return found

    def list(self) -> list[Workspace]:
        with self._lock:
            return [Workspace(row.slug, row.display_name, row.status, row.id) for row in self._rows.values()]

    def create(self, slug: str, display_name: str, id: str = "") -> Workspace:
        with self._lock:
            current = self._rows.get(slug)
            if current is not None and current.status == ACTIVE:
                raise FileExistsError(slug)
            row = Workspace(slug, display_name, ACTIVE, id or (current.id if current else ""))
            self._rows[slug] = row
            return Workspace(row.slug, row.display_name, row.status, row.id)

    def archive(self, slug: str) -> Workspace | None:
        with self._lock:
            row = self._rows.get(slug)
            if row is None:
                return None
            row.status = ARCHIVED
            return Workspace(row.slug, row.display_name, row.status, row.id)

    def remember_id(self, slug: str, id: str) -> None:
        with self._lock:
            row = self._rows.get(slug)
            if row is not None and id:
                row.id = id

    def join(self, slug: str, project: str) -> None:
        with self._lock:
            names = self._members.setdefault(slug, [])
            if project not in names:
                names.append(project)
                self._save_members()

    def members_of(self, slug: str) -> list[str]:
        with self._lock:
            return list(self._members.get(slug, []))

    def _load_members(self) -> None:
        if not self._members_path or not os.path.isfile(self._members_path):
            return
        try:
            data = json.loads(open(self._members_path, encoding="utf-8").read())
        except (OSError, json.JSONDecodeError):
            return
        if not isinstance(data, dict):
            return
        for slug, projects in data.items():
            if isinstance(projects, list):
                self._members[str(slug)] = [str(item) for item in projects if str(item).strip()]

    def _save_members(self) -> None:
        if not self._members_path:
            return
        os.makedirs(os.path.dirname(self._members_path) or ".", exist_ok=True)
        tmp = self._members_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump(self._members, handle, sort_keys=True)
            handle.write("\n")
        os.replace(tmp, self._members_path)


class LocalApi:
    """The install's HTTP API. The token never leaves this process."""

    def __init__(self, base_url: str, token: str, opener=None) -> None:
        self.base = base_url.rstrip("/")
        self._token = token
        self._opener = opener or urllib.request.urlopen

    def call(self, method: str, path: str, body: bytes | None = None) -> tuple[int, bytes]:
        req = urllib.request.Request(self.base + path, data=body, method=method)
        req.add_header("Authorization", "Bearer " + self._token)
        if body is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with self._opener(req, timeout=30) as resp:
                return int(resp.status), resp.read()
        except urllib.error.HTTPError as exc:
            return int(exc.code), exc.read()


def _meta(context) -> dict[str, str]:
    raw = context.invocation_metadata() if hasattr(context, "invocation_metadata") else ()
    return {str(key): str(value) for key, value in (raw or ())}


def _project(context) -> str:
    project = _meta(context).get(PROJECT_META, "").strip()
    if not project:
        context.abort(grpc.StatusCode.FAILED_PRECONDITION, "x-signals-project is required")
    return project


def _require_project(context) -> None:
    _project(context)


def _require_signals(context) -> str:
    """The Signals instance at a facility. Other projects join instead."""
    project = _project(context)
    if project != SIGNALS_PROJECT:
        context.abort(
            grpc.StatusCode.FAILED_PRECONDITION,
            "the Signals instance at a facility creates its workspace; join the existing one",
        )
    return project


def members_path() -> str:
    explicit = (os.environ.get("FOUNDRY_ENGINE_MEMBERS") or "").strip()
    if explicit:
        return explicit
    state = (os.environ.get("DEVENV_STATE") or "").strip()
    if state:
        return os.path.join(state, "foundry-members.json")
    return ""


def _slug(value: str, context) -> str:
    slug = (value or "").strip()
    if not _SLUG.match(slug):
        context.abort(
            grpc.StatusCode.INVALID_ARGUMENT,
            "slug must be a location segment: a letter, then letters, digits, or hyphens",
        )
    return slug


def _name(value: str, context) -> str:
    name = " ".join((value or "").split())
    if not name or len(name) > 255:
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "display_name is required")
    return name


def _json_object(value: str, context) -> dict:
    text = (value or "").strip()
    if not text:
        return {}
    try:
        parsed = json.loads(text)
    except json.JSONDecodeError:
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "body_json is not JSON")
    if not isinstance(parsed, dict):
        return {}
    return parsed


def _json_body(value: str, context) -> bytes:
    text = (value or "").strip()
    if not text:
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "body_json is required")
    try:
        parsed = json.loads(text)
    except json.JSONDecodeError:
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "body_json is not JSON")
    if not isinstance(parsed, (dict, list)):
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "body_json must be an object or an array")
    return text.encode()


def product_from_env() -> FoundryProductServicer:
    """The live servicer. No token in the environment means graph calls refuse."""
    base = (os.environ.get("FOUNDRY_API_URL") or "").strip()
    token = (os.environ.get("FOUNDRY_LOCAL_TOKEN") or "").strip()
    api = LocalApi(base, token) if base and token else None
    servicer = FoundryProductServicer(Book(members_path()), api)
    if api is not None:
        _remember_directory_ids(servicer)
    return servicer


def _remember_directory_ids(servicer: FoundryProductServicer) -> None:
    """Copy directory ids onto the facility book. A failed read leaves them empty."""
    status, raw = servicer.api.call("GET", "/v1/workspaces")
    if status >= 400:
        return
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return
    rows = payload.get("workspaces") if isinstance(payload, dict) else None
    if not isinstance(rows, list):
        return
    for row in rows:
        if not isinstance(row, dict):
            continue
        slug = str(row.get("slug") or "")
        if slug:
            servicer.book.remember_id(slug, str(row.get("id") or ""))


class FoundryProductServicer(fpb_grpc.FoundryServicer):
    def __init__(self, book: Book | None = None, api: LocalApi | None = None) -> None:
        self.book = book or Book()
        self.api = api

    def GetWorkspace(self, request, context):
        slug = (request.slug or "").strip() or HOME_SLUG
        row = self.book.get(slug)
        if row is None:
            context.abort(grpc.StatusCode.NOT_FOUND, f"this peer has no workspace {slug!r}")
        return row.message()

    def ListWorkspaces(self, request, context):
        return fpb.ListWorkspacesResponse(workspaces=[row.message() for row in self.book.list()])

    def CreateWorkspace(self, request, context):
        _require_signals(context)
        slug = _slug(request.slug, context)
        name = _name(request.display_name, context)
        directory_id = ""
        if self.api is not None:
            status, raw = self.api.call(
                "POST",
                "/v1/workspaces",
                json.dumps({"slug": slug, "displayName": name, "region": "local"}).encode(),
            )
            if status == 409:
                context.abort(grpc.StatusCode.ALREADY_EXISTS, f"workspace {slug!r} already exists")
            if status >= 400:
                context.abort(grpc.StatusCode.UNAVAILABLE, "the foundry api refused the workspace")
            try:
                directory_id = str(json.loads(raw).get("id") or "")
            except json.JSONDecodeError:
                directory_id = ""
        try:
            row = self.book.create(slug, name, directory_id)
        except FileExistsError:
            context.abort(grpc.StatusCode.ALREADY_EXISTS, f"workspace {slug!r} already exists")
        return row.message()

    def ArchiveWorkspace(self, request, context):
        _require_signals(context)
        slug = _slug(request.slug, context)
        row = self.book.archive(slug)
        if row is None:
            context.abort(grpc.StatusCode.NOT_FOUND, f"this peer has no workspace {slug!r}")
        return row.message()

    def JoinWorkspace(self, request, context):
        project = _project(context)
        slug = (request.workspace_slug or "").strip() or HOME_SLUG
        row = self._active(slug, context)
        self.book.join(row.slug, project)
        return fpb.Membership(workspace_slug=row.slug, project=project, status=ACTIVE)

    def ListMembers(self, request, context):
        slug = (request.workspace_slug or "").strip() or HOME_SLUG
        row = self._active(slug, context)
        return fpb.ListMembersResponse(
            members=[
                fpb.Membership(workspace_slug=row.slug, project=project, status=ACTIVE)
                for project in self.book.members_of(row.slug)
            ]
        )

    def ListSources(self, request, context):
        slug = (request.workspace_slug or "").strip() or HOME_SLUG
        row = self._active(slug, context)
        sources = [item for item in self.book.sources if item.workspace_slug in ("", row.slug)]
        return fpb.ListSourcesResponse(sources=sources)

    def ReadGraph(self, request, context):
        row = self._active((request.workspace_slug or "").strip() or HOME_SLUG, context)
        parsed = _json_object(request.body_json, context)
        if parsed.get("op") == "search_traces":
            project = _project(context)
            if project != "gaius":
                context.abort(
                    grpc.StatusCode.PERMISSION_DENIED,
                    "trace search is limited to project gaius",
                )
            from foundry_engine.cdc import Helix
            from foundry_engine.trace_load import search_traces

            try:
                hits = search_traces(Helix(), str(parsed.get("query") or ""), project="gaius")
            except Exception as exc:
                context.abort(grpc.StatusCode.UNAVAILABLE, f"#QS.00000009.HELIXDOWN {exc}")
            return fpb.GraphResponse(body_json=json.dumps({"hits": hits}))
        ontology = (request.ontology_id or "").strip()
        load = (request.load_id or "").strip()
        if not ontology or not load:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "ontology_id and load_id are required")
        body = _json_body(request.body_json, context)
        raw = self._forward(
            context,
            "POST",
            f"/v1/workspaces/{row.id}/foundry/ontologies/{ontology}/loads/{load}:read",
            body,
            row,
        )
        return fpb.GraphResponse(body_json=raw.decode())

    def WriteGraph(self, request, context):
        _require_project(context)
        row = self._active((request.workspace_slug or "").strip() or HOME_SLUG, context)
        ontology = (request.ontology_id or "").strip()
        if not ontology:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "ontology_id is required")
        body = _json_body(request.body_json, context)
        raw = self._forward(
            context,
            "POST",
            f"/v1/workspaces/{row.id}/foundry/ontologies/{ontology}/loads",
            body,
            row,
        )
        return fpb.GraphResponse(body_json=raw.decode())

    def Ask(self, request, context):
        row = self._active((request.workspace_slug or "").strip() or HOME_SLUG, context)
        ontology = (request.ontology_id or "").strip()
        if not ontology:
            context.abort(grpc.StatusCode.INVALID_ARGUMENT, "ontology_id is required")
        body = _json_body(request.body_json, context)
        raw = self._forward(
            context,
            "POST",
            f"/v1/workspaces/{row.id}/foundry/ontologies/{ontology}/questions",
            body,
            row,
        )
        return fpb.AskResponse(body_json=raw.decode())

    def _active(self, slug: str, context) -> Workspace:
        row = self.book.get(slug)
        if row is None:
            context.abort(grpc.StatusCode.NOT_FOUND, f"this peer has no workspace {slug!r}")
        if row.status != ACTIVE:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, f"workspace {slug!r} is archived")
        return row

    def _forward(self, context, method: str, path: str, body: bytes, row: Workspace) -> bytes:
        if self.api is None:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, "the foundry api is not configured")
        if not row.id:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, "workspace has no directory id yet")
        status, raw = self.api.call(method, path, body)
        if status >= 400:
            context.abort(grpc.StatusCode.UNAVAILABLE, "the foundry api refused the graph call")
        return raw
