import subprocess

import pytest

from foundry_engine.config import PROJECT
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb
from foundry_engine.s2s import (
    announced_peers,
    announce_targets,
    build_announce,
    build_source_posture,
    clear_announced,
    local_response,
    local_surfaces,
    our_engine_target,
    remember_announce,
    repo_root,
)


@pytest.fixture(autouse=True)
def _peers(monkeypatch):
    clear_announced()
    monkeypatch.delenv("FOUNDRY_ENGINE_PEERS", raising=False)
    monkeypatch.delenv("FOUNDRY_PRIMARY_UI", raising=False)
    monkeypatch.delenv("FOUNDRY_ORIGIN", raising=False)
    monkeypatch.delenv("FOUNDRY_ADVERTISE_HOST", raising=False)
    monkeypatch.delenv("SIGNALS_ADVERTISE_HOST", raising=False)
    monkeypatch.setenv("FOUNDRY_ENGINE_DIRECTORY", "none")
    monkeypatch.setattr("foundry_engine.s2s._machine_host", lambda: "")
    yield
    clear_announced()


def test_loopback_ui_is_not_advertised():
    assert local_surfaces() == []
    assert our_engine_target(51051) == ""
    assert build_announce(51051) is None


def test_machine_name_is_the_primary_surface(monkeypatch):
    monkeypatch.setattr("foundry_engine.s2s._machine_host", lambda: "lab.example")
    surfaces = local_surfaces(False)
    assert [(item.kind, item.url, item.healthy) for item in surfaces] == [
        ("primary", "http://lab.example:3000", False),
    ]
    sent = build_announce(51051, healthy=False)
    assert sent is not None
    assert sent.project == "foundry"
    assert sent.engine_target == "lab.example:51051"
    assert sent.surfaces[0].url == "http://lab.example:3000"


def test_announce_goes_to_the_directory_and_peers(monkeypatch):
    monkeypatch.setattr("foundry_engine.s2s._machine_host", lambda: "lab.example")
    monkeypatch.setenv("FOUNDRY_ENGINE_DIRECTORY", "127.0.0.1:50551")
    monkeypatch.setenv("FOUNDRY_ENGINE_PEERS", "gaius=127.0.0.1:50051,foundry=lab.example:51051")
    assert announce_targets(51051) == ["127.0.0.1:50551", "127.0.0.1:50051"]
    resp = local_response(zpb.SERVER_QUERY_KIND_PEERS)
    assert [(peer.project, peer.target) for peer in resp.peers] == [
        ("gaius", "lab.example:50051"),
    ]


def test_primary_ui_is_advertised(monkeypatch):
    monkeypatch.setenv("FOUNDRY_PRIMARY_UI", "http://foundry.example:3000")
    surfaces = local_surfaces()
    assert len(surfaces) == 1
    assert surfaces[0].kind == "primary"
    assert surfaces[0].url == "http://foundry.example:3000"


def test_peers_are_configured_and_announced(monkeypatch):
    monkeypatch.setenv("FOUNDRY_ENGINE_PEERS", "gaius=127.0.0.1:50051, foundry=127.0.0.1:51051")
    ok, ttl, err = remember_announce(
        project="aegir",
        engine_target="127.0.0.1:50151",
        ttl_seconds=90,
    )
    assert (ok, ttl, err) == (True, 90, "")
    resp = local_response(zpb.SERVER_QUERY_KIND_PEERS)
    assert [(peer.project, peer.target) for peer in resp.peers] == [
        ("gaius", "127.0.0.1:50051"),
        ("aegir", "127.0.0.1:50151"),
    ]


def test_announce_refuses_a_bad_join():
    ok, _, err = remember_announce(project="", engine_target="127.0.0.1:1", ttl_seconds=90)
    assert ok is False
    assert err == "project is required"
    ok, _, err = remember_announce(project="foundry", engine_target="127.0.0.1:1", ttl_seconds=90)
    assert ok is False
    ok, _, err = remember_announce(project="gaius", engine_target="nosuch", ttl_seconds=90)
    assert ok is False
    ok, _, err = remember_announce(project="gaius", engine_target="127.0.0.1:1", ttl_seconds=1)
    assert ok is False
    remember_announce(project="gaius", engine_target="127.0.0.1:1", ttl_seconds=90, now=0)
    assert announced_peers(now=90) == []


def test_surfaces_query(monkeypatch):
    monkeypatch.setenv("FOUNDRY_PRIMARY_UI", "https://foundry.example")
    resp = local_response(zpb.SERVER_QUERY_KIND_SURFACES)
    assert resp.project == PROJECT
    assert [item.url for item in resp.surfaces] == ["https://foundry.example"]


def test_unserved_kind_names_the_project_only():
    resp = local_response(zpb.SERVER_QUERY_KIND_WORKLOADS)
    assert resp.project == PROJECT
    assert list(resp.workloads) == []
    assert list(resp.peers) == []


def test_source_posture_names_the_protocol_pin():
    root = repo_root()
    pinned = subprocess.check_output(
        ["git", "-C", str(root), "rev-parse", ":components/signals-protocol"],
        text=True,
    ).strip()
    checked = subprocess.check_output(
        ["git", "-C", str(root / "components" / "signals-protocol"), "rev-parse", "HEAD"],
        text=True,
    ).strip()
    posture = build_source_posture(root)
    assert posture.project == PROJECT
    assert posture.head
    assert len(posture.submodules) == 1
    sub = posture.submodules[0]
    assert sub.path == "components/signals-protocol"
    assert sub.pinned_sha == pinned
    assert sub.checked_out_sha == checked


def test_remotes_come_from_git():
    resp = local_response(zpb.SERVER_QUERY_KIND_REMOTES)
    assert any(remote.name == "origin" for remote in resp.remotes)
    assert resp.head
