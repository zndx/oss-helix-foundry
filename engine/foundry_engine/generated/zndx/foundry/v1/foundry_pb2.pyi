from google.protobuf.internal import containers as _containers
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Iterable as _Iterable, Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class Workspace(_message.Message):
    __slots__ = ("id", "slug", "display_name", "status")
    ID_FIELD_NUMBER: _ClassVar[int]
    SLUG_FIELD_NUMBER: _ClassVar[int]
    DISPLAY_NAME_FIELD_NUMBER: _ClassVar[int]
    STATUS_FIELD_NUMBER: _ClassVar[int]
    id: str
    slug: str
    display_name: str
    status: str
    def __init__(self, id: _Optional[str] = ..., slug: _Optional[str] = ..., display_name: _Optional[str] = ..., status: _Optional[str] = ...) -> None: ...

class GetWorkspaceRequest(_message.Message):
    __slots__ = ("slug",)
    SLUG_FIELD_NUMBER: _ClassVar[int]
    slug: str
    def __init__(self, slug: _Optional[str] = ...) -> None: ...

class ListWorkspacesRequest(_message.Message):
    __slots__ = ()
    def __init__(self) -> None: ...

class ListWorkspacesResponse(_message.Message):
    __slots__ = ("workspaces",)
    WORKSPACES_FIELD_NUMBER: _ClassVar[int]
    workspaces: _containers.RepeatedCompositeFieldContainer[Workspace]
    def __init__(self, workspaces: _Optional[_Iterable[_Union[Workspace, _Mapping]]] = ...) -> None: ...

class CreateWorkspaceRequest(_message.Message):
    __slots__ = ("slug", "display_name")
    SLUG_FIELD_NUMBER: _ClassVar[int]
    DISPLAY_NAME_FIELD_NUMBER: _ClassVar[int]
    slug: str
    display_name: str
    def __init__(self, slug: _Optional[str] = ..., display_name: _Optional[str] = ...) -> None: ...

class ArchiveWorkspaceRequest(_message.Message):
    __slots__ = ("slug",)
    SLUG_FIELD_NUMBER: _ClassVar[int]
    slug: str
    def __init__(self, slug: _Optional[str] = ...) -> None: ...

class JoinWorkspaceRequest(_message.Message):
    __slots__ = ("workspace_slug",)
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    def __init__(self, workspace_slug: _Optional[str] = ...) -> None: ...

class Membership(_message.Message):
    __slots__ = ("workspace_slug", "project", "status")
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    PROJECT_FIELD_NUMBER: _ClassVar[int]
    STATUS_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    project: str
    status: str
    def __init__(self, workspace_slug: _Optional[str] = ..., project: _Optional[str] = ..., status: _Optional[str] = ...) -> None: ...

class ListMembersRequest(_message.Message):
    __slots__ = ("workspace_slug",)
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    def __init__(self, workspace_slug: _Optional[str] = ...) -> None: ...

class ListMembersResponse(_message.Message):
    __slots__ = ("members",)
    MEMBERS_FIELD_NUMBER: _ClassVar[int]
    members: _containers.RepeatedCompositeFieldContainer[Membership]
    def __init__(self, members: _Optional[_Iterable[_Union[Membership, _Mapping]]] = ...) -> None: ...

class Source(_message.Message):
    __slots__ = ("id", "kind", "title", "at", "uri", "workspace_slug")
    ID_FIELD_NUMBER: _ClassVar[int]
    KIND_FIELD_NUMBER: _ClassVar[int]
    TITLE_FIELD_NUMBER: _ClassVar[int]
    AT_FIELD_NUMBER: _ClassVar[int]
    URI_FIELD_NUMBER: _ClassVar[int]
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    id: str
    kind: str
    title: str
    at: str
    uri: str
    workspace_slug: str
    def __init__(self, id: _Optional[str] = ..., kind: _Optional[str] = ..., title: _Optional[str] = ..., at: _Optional[str] = ..., uri: _Optional[str] = ..., workspace_slug: _Optional[str] = ...) -> None: ...

class ListSourcesRequest(_message.Message):
    __slots__ = ("workspace_slug",)
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    def __init__(self, workspace_slug: _Optional[str] = ...) -> None: ...

class ListSourcesResponse(_message.Message):
    __slots__ = ("sources",)
    SOURCES_FIELD_NUMBER: _ClassVar[int]
    sources: _containers.RepeatedCompositeFieldContainer[Source]
    def __init__(self, sources: _Optional[_Iterable[_Union[Source, _Mapping]]] = ...) -> None: ...

class ReadGraphRequest(_message.Message):
    __slots__ = ("workspace_slug", "ontology_id", "load_id", "body_json")
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    ONTOLOGY_ID_FIELD_NUMBER: _ClassVar[int]
    LOAD_ID_FIELD_NUMBER: _ClassVar[int]
    BODY_JSON_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    ontology_id: str
    load_id: str
    body_json: str
    def __init__(self, workspace_slug: _Optional[str] = ..., ontology_id: _Optional[str] = ..., load_id: _Optional[str] = ..., body_json: _Optional[str] = ...) -> None: ...

class WriteGraphRequest(_message.Message):
    __slots__ = ("workspace_slug", "ontology_id", "body_json")
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    ONTOLOGY_ID_FIELD_NUMBER: _ClassVar[int]
    BODY_JSON_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    ontology_id: str
    body_json: str
    def __init__(self, workspace_slug: _Optional[str] = ..., ontology_id: _Optional[str] = ..., body_json: _Optional[str] = ...) -> None: ...

class GraphResponse(_message.Message):
    __slots__ = ("body_json",)
    BODY_JSON_FIELD_NUMBER: _ClassVar[int]
    body_json: str
    def __init__(self, body_json: _Optional[str] = ...) -> None: ...

class AskRequest(_message.Message):
    __slots__ = ("workspace_slug", "ontology_id", "body_json")
    WORKSPACE_SLUG_FIELD_NUMBER: _ClassVar[int]
    ONTOLOGY_ID_FIELD_NUMBER: _ClassVar[int]
    BODY_JSON_FIELD_NUMBER: _ClassVar[int]
    workspace_slug: str
    ontology_id: str
    body_json: str
    def __init__(self, workspace_slug: _Optional[str] = ..., ontology_id: _Optional[str] = ..., body_json: _Optional[str] = ...) -> None: ...

class AskResponse(_message.Message):
    __slots__ = ("body_json",)
    BODY_JSON_FIELD_NUMBER: _ClassVar[int]
    body_json: str
    def __init__(self, body_json: _Optional[str] = ...) -> None: ...
