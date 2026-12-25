"""The components this peer presents.

Site, API, ontology agent, and Founder. Founder is not a process: the API
serves it. A probe is one HTTP GET with a short timeout. Any answer below 500,
including a refusal, means the process is up. The body is never read, and no
credential is sent.
"""

from __future__ import annotations

import os
import urllib.error
import urllib.request
from collections.abc import Callable
from dataclasses import dataclass

PROBE_TIMEOUT_S = 0.4

# (url) -> HTTP status. Raise TimeoutError or OSError when nothing answered.
Transport = Callable[[str], int]


@dataclass(frozen=True)
class Component:
    id: str
    title: str
    kind: str
    target: str
    healthy: bool
    detail: str


@dataclass(frozen=True)
class _Spec:
    id: str
    title: str
    kind: str
    env: str
    default: str
    absent: str


_SPECS = (
    _Spec(
        "site",
        "Site",
        "ui",
        "FOUNDRY_SITE_URL",
        "http://127.0.0.1:3000",
        "The site URL is not set.",
    ),
    _Spec(
        "api",
        "API",
        "api",
        "FOUNDRY_API_URL",
        "http://127.0.0.1:8081",
        "The API URL is not set.",
    ),
    _Spec(
        "ontology-agent",
        "Ontology agent",
        "agent",
        "FOUNDRY_ONTOLOGY_AGENT_URL",
        "",
        "This process serves ontology_agent.v1.Agent. Completions use the thinking capability.",
    ),
)


def _url(spec: _Spec) -> str:
    if spec.env in os.environ:
        return os.environ[spec.env].strip()
    return spec.default


def _http(url: str) -> int:
    request = urllib.request.Request(url, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=PROBE_TIMEOUT_S) as response:
            return int(response.status)
    except urllib.error.HTTPError as exc:
        return int(exc.code)


def _probe(url: str, transport: Transport) -> tuple[bool, str]:
    if not url:
        return False, "not configured"
    try:
        status = transport(url)
    except TimeoutError:
        return False, "timed out"
    except OSError:
        return False, "not answering"
    if status >= 500:
        return False, f"HTTP {status}"
    return True, f"HTTP {status}"


def catalog(transport: Transport | None = None) -> list[Component]:
    """Probe the published components and derive Founder from the API."""
    send = transport or _http
    out: list[Component] = []
    api: Component | None = None
    for spec in _SPECS:
        target = _url(spec)
        if spec.id == "ontology-agent" and not target:
            item = Component(spec.id, spec.title, spec.kind, "grpc://127.0.0.1:51051", True, spec.absent)
        elif not target:
            item = Component(spec.id, spec.title, spec.kind, "", False, spec.absent)
        else:
            healthy, detail = _probe(target, send)
            item = Component(spec.id, spec.title, spec.kind, target, healthy, detail)
        out.append(item)
        if spec.id == "api":
            api = item
    assert api is not None
    if api.healthy:
        founder = Component(
            "founder",
            "Founder",
            "assistant",
            api.target,
            True,
            "Served by the API.",
        )
    else:
        founder = Component(
            "founder",
            "Founder",
            "assistant",
            api.target,
            False,
            "The API is not answering.",
        )
    out.append(founder)
    return out


def product_up(components: list[Component]) -> bool:
    """True when the site or the API answered. That is the ontology capability."""
    return any(item.id in {"site", "api"} and item.healthy for item in components)
