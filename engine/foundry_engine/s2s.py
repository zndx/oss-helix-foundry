"""Server-to-server helpers for Engine/ServerQuery and Engine/Announce.

Pairwise snapshots. This module does not invent remotes, peers, or a UI URL.
A loopback primary UI is not advertised: with no public host, surfaces stay empty.
"""

from __future__ import annotations

import os
import subprocess
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlparse, urlunparse

from foundry_engine.config import PROJECT
from foundry_engine.generated.zndx.engine.v1 import engine_pb2 as zpb

_LOOPBACK = frozenset({"", "localhost", "127.0.0.1", "0.0.0.0", "::1", "::"})
DEFAULT_ANNOUNCE_TTL_S = 90
MIN_ANNOUNCE_TTL_S = 15
MAX_ANNOUNCE_TTL_S = 600

_LOCK = threading.Lock()


@dataclass(frozen=True)
class AnnouncedPeer:
    project: str
    target: str
    expires_at: float


_ANNOUNCED: dict[str, AnnouncedPeer] = {}


def is_loopback_host(host: str) -> bool:
    name = (host or "").strip().strip("[]").lower()
    return not name or name in _LOOPBACK or name.startswith("127.")


def advertise_host() -> str:
    """A host other engines can dial. Empty when only loopback is known."""
    for key in ("FOUNDRY_ADVERTISE_HOST", "SIGNALS_ADVERTISE_HOST"):
        raw = (os.environ.get(key) or "").strip()
        host = raw.split("/")[-1].split(":")[0].strip("[]")
        if host and not is_loopback_host(host):
            return host
    return ""


def _rewrite(url: str) -> str:
    host = advertise_host()
    if not url or not host:
        return url
    parsed = urlparse(url)
    if not parsed.hostname or not is_loopback_host(parsed.hostname):
        return url
    netloc = f"{host}:{parsed.port}" if parsed.port else host
    return urlunparse((parsed.scheme or "http", netloc, parsed.path, "", "", ""))


def primary_ui() -> str:
    """This install's site, as a hostname URL. Never loopback."""
    raw = (os.environ.get("FOUNDRY_PRIMARY_UI") or os.environ.get("FOUNDRY_ORIGIN") or "").strip()
    if not raw:
        raw = "http://127.0.0.1:3000"
    rewritten = _rewrite(raw)
    parsed = urlparse(rewritten)
    if parsed.hostname and not is_loopback_host(parsed.hostname):
        return rewritten
    return ""


def local_surfaces() -> list[zpb.Surface]:
    url = primary_ui()
    if not url:
        return []
    return [zpb.Surface(kind="primary", url=url, healthy=True)]


def our_engine_target(port: int) -> str:
    host = advertise_host() or "127.0.0.1"
    return f"{host}:{port}"


def repo_root() -> Path:
    raw = (os.environ.get("FOUNDRY_REPO_ROOT") or "").strip()
    if raw:
        return Path(raw)
    here = Path(__file__).resolve()
    for cand in (here, *here.parents):
        if (cand / ".git").exists() and (cand / "engine" / "foundry_engine").exists():
            return cand
    return Path.cwd()


def _git(args: list[str], cwd: Path | None = None) -> str:
    try:
        proc = subprocess.run(
            ["git", *args],
            cwd=cwd,
            check=False,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError:
        return ""
    if proc.returncode != 0:
        return ""
    return (proc.stdout or "").strip()


def list_named_remotes(root: Path | None = None) -> list[tuple[str, str]]:
    text = _git(["-C", str(root or repo_root()), "remote", "-v"])
    seen: dict[str, str] = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        name, url = parts[0], parts[1]
        if "(push)" in line and name in seen:
            continue
        seen.setdefault(name, url)
    return list(seen.items())


def advertised_head(root: Path | None = None) -> str:
    return _git(["-C", str(root or repo_root()), "rev-parse", "HEAD"])


def _dirty(cwd: Path) -> bool:
    return bool(_git(["-C", str(cwd), "status", "--porcelain"]))


def _gitlink(root: Path, path: str) -> str:
    # The index holds a pin that HEAD does not, until this vendor commit lands.
    indexed = _git(["-C", str(root), "rev-parse", f":{path}"])
    if indexed:
        return indexed
    return _git(["-C", str(root), "rev-parse", f"HEAD:{path}"])


def build_source_posture(root: Path | None = None) -> zpb.SourcePosture:
    checkout = Path(root or repo_root())
    branch = _git(["-C", str(checkout), "rev-parse", "--abbrev-ref", "HEAD"])
    if branch == "HEAD":
        branch = ""
    posture = zpb.SourcePosture(
        project=PROJECT,
        checkout=str(checkout),
        branch=branch,
        head=advertised_head(checkout),
        running_sha=advertised_head(checkout),
        dirty=_dirty(checkout),
    )
    protocol = checkout / "components" / "signals-protocol"
    pinned = _gitlink(checkout, "components/signals-protocol")
    checked = _git(["-C", str(protocol), "rev-parse", "HEAD"]) if protocol.is_dir() else ""
    if pinned or checked:
        posture.submodules.add(
            path="components/signals-protocol",
            name="signals-protocol",
            pinned_sha=pinned,
            checked_out_sha=checked,
            dirty=_dirty(protocol) if protocol.is_dir() else False,
        )
    return posture


def configured_peers() -> list[tuple[str, str]]:
    """FOUNDRY_ENGINE_PEERS=gaius=127.0.0.1:50051,aegir=127.0.0.1:50151."""
    raw = os.environ.get("FOUNDRY_ENGINE_PEERS") or ""
    out: list[tuple[str, str]] = []
    for part in raw.split(","):
        item = part.strip()
        if "=" not in item:
            continue
        project, target = (piece.strip() for piece in item.split("=", 1))
        if not project or not target or project.lower() == PROJECT:
            continue
        out.append((project, target))
    return out


def _now() -> float:
    return time.monotonic()


def announced_peers(now: float | None = None) -> list[tuple[str, str]]:
    moment = _now() if now is None else now
    with _LOCK:
        expired = [key for key, peer in _ANNOUNCED.items() if peer.expires_at <= moment]
        for key in expired:
            del _ANNOUNCED[key]
        return [(peer.project, peer.target) for peer in _ANNOUNCED.values()]


def remember_announce(
    *,
    project: str,
    engine_target: str,
    ttl_seconds: int,
    now: float | None = None,
) -> tuple[bool, int, str]:
    """Remember a peer until its TTL. Returns accepted, ttl kept, error."""
    name = (project or "").strip()
    target = (engine_target or "").strip()
    if not name:
        return False, 0, "project is required"
    if name.lower() == PROJECT:
        return False, 0, "a peer does not announce this engine to itself"
    if ":" not in target or not target.split(":", 1)[0].strip():
        return False, 0, "engine_target must be host:port"
    ttl = int(ttl_seconds or 0) or DEFAULT_ANNOUNCE_TTL_S
    if ttl < MIN_ANNOUNCE_TTL_S or ttl > MAX_ANNOUNCE_TTL_S:
        return False, 0, f"ttl_seconds must be {MIN_ANNOUNCE_TTL_S}..{MAX_ANNOUNCE_TTL_S}"
    moment = _now() if now is None else now
    with _LOCK:
        _ANNOUNCED[name.lower()] = AnnouncedPeer(name, target, moment + ttl)
    return True, ttl, ""


def clear_announced() -> None:
    with _LOCK:
        _ANNOUNCED.clear()


def local_response(kind: int, *, root: Path | None = None) -> zpb.ServerQueryResponse:
    """Answer one ServerQuery kind. An unserved kind is the project name alone."""
    resp = zpb.ServerQueryResponse(project=PROJECT)
    if kind in (zpb.SERVER_QUERY_KIND_UNSPECIFIED, zpb.SERVER_QUERY_KIND_REMOTES):
        resp.remotes.extend(zpb.GitRemote(name=name, url=url) for name, url in list_named_remotes(root))
        resp.head = advertised_head(root)
    elif kind == zpb.SERVER_QUERY_KIND_PEERS:
        seen: set[str] = set()
        for project, target in (*configured_peers(), *announced_peers()):
            key = project.strip().lower()
            if not key or key in seen or key == PROJECT:
                continue
            seen.add(key)
            resp.peers.append(zpb.PeerHint(project=project, target=target))
    elif kind == zpb.SERVER_QUERY_KIND_SURFACES:
        resp.surfaces.extend(local_surfaces())
    elif kind == zpb.SERVER_QUERY_KIND_SOURCE_POSTURE:
        resp.posture.CopyFrom(build_source_posture(root))
    return resp
