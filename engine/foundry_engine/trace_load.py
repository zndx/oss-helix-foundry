"""Load Gaius cycle rows into the Helix load the lattice reads back.

Gaius does not call Helix. This module runs in the Foundry engine. The
only products loaded are gaius.cognition.cycle and gaius.theta.cycle, and
every node carries project=gaius.
"""

from __future__ import annotations

import os
from typing import Any

from foundry_engine.cdc import Helix, Row, _eq, _prop

TRACE_PRODUCTS = ("gaius.cognition.cycle", "gaius.theta.cycle")
LOAD_ID = "gaius-traces"
TENANT_ID = os.environ.get("FOUNDRY_HELIX_TENANT", "01MAN23F947H10B343XF2WK9MP")
SPAN_KIND = "AGENT"


def thought_type_of(details: list[dict[str, Any]], tx_id: str, agent: str) -> str:
    key = f"thought_type.{agent}"
    for row in details:
        if str(row.get("t") or "") == tx_id and str(row.get("a") or "") == key:
            return str(row.get("v") or "")
    return ""


def trace_records(
    exchanges: list[dict[str, Any]],
    details: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """One record per child span. Other products are dropped."""
    out = []
    for row in exchanges:
        product = str(row.get("product_id") or "")
        if product not in TRACE_PRODUCTS:
            continue
        tx_id = str(row.get("tx_id") or "")
        agent = str(row.get("agent") or "")
        if not tx_id or not agent or agent == "cycle":
            continue
        text = str(row.get("message") or "")
        kind = thought_type_of(details, tx_id, agent) or str(row.get("quality") or "")
        out.append(
            {
                "product_id": product,
                "tx_id": tx_id,
                "agent": agent,
                "trace_id": f"{tx_id}/{agent}",
                "text": text,
                "thought_type": kind,
                "project": "gaius",
            }
        )
    return out


def _row(type_name: str, key: str, name: str, fields: dict[str, str]) -> Row:
    props = [_prop(prop, value, "string") for prop, value in fields.items() if value]
    if not any(item[0] == "name" for item in props):
        props.append(_prop("name", name, "string"))
    if not any(item[0] == "entity_key" for item in props):
        props.append(_prop("entity_key", key, "string"))
    return Row(type_name, key, name, props)


def nodes_for(records: list[dict[str, Any]]) -> tuple[list[Row], list[Row]]:
    manifests: list[Row] = []
    traces: list[Row] = []
    seen: set[str] = set()
    for record in records:
        tx_id = record["tx_id"]
        if tx_id not in seen:
            seen.add(tx_id)
            manifests.append(
                _row(
                    "TraceManifest",
                    tx_id,
                    record["product_id"],
                    {
                        "product_id": record["product_id"],
                        "snapshot_id": tx_id,
                        "project": "gaius",
                    },
                )
            )
        traces.append(
            _row(
                "AgentTrace",
                record["trace_id"],
                SPAN_KIND,
                {
                    "trace_id": record["trace_id"],
                    "session_id": tx_id,
                    "project": "gaius",
                    "genus_code": SPAN_KIND.lower(),
                    "genus_label": SPAN_KIND,
                    "text": record["text"],
                    "thought_type": record["thought_type"],
                    "snapshot_id": tx_id,
                },
            )
        )
    return manifests, traces


def hits_from(nodes: list[dict[str, Any]], query: str, *, project: str = "gaius") -> list[dict[str, str]]:
    """Keep nodes whose text contains every query token. Other projects drop."""
    tokens = [part.lower() for part in query.split() if part]
    found = []
    for node in nodes:
        if str(node.get("project") or "") != project:
            continue
        text = str(node.get("text") or "")
        kind = str(node.get("thought_type") or "")
        hay = f"{text} {kind}".lower()
        if tokens and not all(token in hay for token in tokens):
            continue
        trace_id = str(node.get("trace_id") or node.get("entity_key") or "")
        tx_id = trace_id.split("/", 1)[0]
        product = str(node.get("product_id") or "")
        uri = ""
        if text.startswith("s3://signals-dataproducts/"):
            uri = text
        found.append(
            {
                "tx_id": tx_id,
                "trace_id": trace_id,
                "thought_type": str(node.get("thought_type") or ""),
                "genus_label": str(node.get("genus_label") or SPAN_KIND),
                "text": text,
                "uri": uri,
                "project": project,
                "product_id": product,
            }
        )
    return found


def load_records(helix: Helix, records: list[dict[str, Any]], *, tenant_id: str = TENANT_ID) -> dict[str, int]:
    manifests, traces = nodes_for(records)
    have_manifest = helix.existing_keys(tenant_id, LOAD_ID, "TraceManifest")
    have_trace = helix.existing_keys(tenant_id, LOAD_ID, "AgentTrace")
    new_manifests = [row for row in manifests if row.entity_key not in have_manifest]
    new_traces = [row for row in traces if row.entity_key not in have_trace]
    helix.write_nodes(tenant_id, LOAD_ID, new_manifests)
    helix.write_nodes(tenant_id, LOAD_ID, new_traces)
    manifest_ids = helix.existing_keys(tenant_id, LOAD_ID, "TraceManifest")
    trace_ids = helix.existing_keys(tenant_id, LOAD_ID, "AgentTrace")
    linked = 0
    for record in records:
        source = trace_ids.get(record["trace_id"])
        target = manifest_ids.get(record["tx_id"])
        if source is None or target is None:
            continue
        fact = f"{record['trace_id']}->{record['tx_id']}"
        helix.write_edge(
            tenant_id,
            LOAD_ID,
            "AgentTrace__belongs_to",
            source,
            target,
            fact,
        )
        linked += 1
    return {
        "manifests": len(new_manifests),
        "traces": len(new_traces),
        "edges": linked,
    }


def read_nodes(helix: Helix, *, tenant_id: str = TENANT_ID, project: str = "gaius") -> list[dict[str, Any]]:
    body = {
        "request_type": "read",
        "query_name": "traces",
        "query": {
            "read": {
                "entries": [
                    {
                        "query": {
                            "name": "traces",
                            "root": {
                                "value_map": {
                                    "input": {
                                        "nodes_where": {
                                            "predicate": {
                                                "and": {
                                                    "predicates": [
                                                        _eq("$label", "AgentTrace"),
                                                        _eq("foundry_load", LOAD_ID),
                                                        _eq("project", project),
                                                    ]
                                                }
                                            }
                                        }
                                    }
                                }
                            },
                        }
                    }
                ],
                "returns": ["traces"],
            }
        },
    }
    answer = helix.query(tenant_id, body)
    return list(answer.get("traces") or [])


def search_traces(helix: Helix, query: str, *, project: str = "gaius") -> list[dict[str, str]]:
    if project != "gaius":
        return []
    return hits_from(read_nodes(helix, project=project), query, project=project)


def fetch_cycles() -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Read the two Gaius cycle products from the Signals views."""
    import sys

    signals = os.environ.get("SIGNALS_ROOT", os.path.expanduser("~/local/src/wxs/signals"))
    src = os.path.join(signals, "src")
    if src not in sys.path:
        sys.path.insert(0, src)
    from signals.impala import impala_connect

    products = ",".join(f"'{item}'" for item in TRACE_PRODUCTS)
    conn = impala_connect()
    try:
        cur = conn.cursor()
        cur.execute(
            "SELECT product_id, tx_id, agent, message "
            "FROM signals_dataproducts.hx_exchange "
            f"WHERE product_id IN ({products})"
        )
        exchanges = [
            {
                "product_id": row[0],
                "tx_id": row[1],
                "agent": row[2],
                "message": row[3],
            }
            for row in cur.fetchall()
        ]
        cur.execute(
            "SELECT e, a, v, t FROM signals_dataproducts.details "
            f"WHERE e IN ({products}) AND a LIKE 'thought_type.%'"
        )
        details = [
            {"e": row[0], "a": row[1], "v": row[2], "t": row[3]}
            for row in cur.fetchall()
        ]
    finally:
        conn.close()
    return exchanges, details
