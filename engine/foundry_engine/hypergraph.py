"""Load settled activation rows as Text, Activation, and Feature nodes."""

from __future__ import annotations

from typing import Any

from foundry_engine.cdc import Helix, Row, _eq, _prop
from foundry_engine.trace_load import LOAD_ID, TENANT_ID

HYPERGRAPH_LOAD = "gaius-hypergraph"


def _row(type_name: str, key: str, name: str, fields: dict[str, str]) -> Row:
    props = [_prop(prop, value, "string") for prop, value in fields.items() if value != ""]
    if not any(item[0] == "name" for item in props):
        props.append(_prop("name", name, "string"))
    props.append(_prop("entity_key", key, "string"))
    props.append(_prop("project", "gaius", "string"))
    return Row(type_name, key, name, props)


def nodes_for(rows: list[dict[str, Any]]) -> tuple[list[Row], list[Row], list[Row]]:
    texts: dict[str, Row] = {}
    activations: dict[str, Row] = {}
    features: dict[str, Row] = {}
    for row in rows:
        ref = str(row.get("ref") or row.get("text_id") or "")
        text_key = ref or str(row.get("text_id"))
        if text_key not in texts:
            texts[text_key] = _row(
                "Text",
                text_key,
                str(row.get("thought_type") or "text"),
                {
                    "ref": ref,
                    "text_id": str(row.get("text_id") or ""),
                    "thought_type": str(row.get("thought_type") or ""),
                    "origin": "agent" if ref.startswith("01") else "open",
                },
            )
        act_key = f"{row.get('text_id')}/{row.get('ts_ns')}/{row.get('pos')}/{row.get('layer')}"
        if act_key not in activations:
            activations[act_key] = _row(
                "Activation",
                act_key,
                act_key,
                {"text_ref": text_key, "layer": str(row.get("layer") or "")},
            )
        feat_key = f"{row.get('layer')}/{row.get('feature_idx')}"
        label = str(row.get("label") or "")
        features[feat_key] = _row(
            "Feature",
            feat_key,
            label or feat_key,
            {
                "feature_idx": str(row.get("feature_idx") or ""),
                "layer": str(row.get("layer") or ""),
                "label": label,
                "feat_val": str(row.get("feat_val") or ""),
            },
        )
    return list(texts.values()), list(activations.values()), list(features.values())


def _keys(row: dict[str, Any]) -> tuple[str, str, str]:
    ref = str(row.get("ref") or row.get("text_id") or "")
    text_key = ref or str(row.get("text_id"))
    act_key = f"{row.get('text_id')}/{row.get('ts_ns')}/{row.get('pos')}/{row.get('layer')}"
    feat_key = f"{row.get('layer')}/{row.get('feature_idx')}"
    return text_key, act_key, feat_key


def load_hypergraph(helix: Helix, rows: list[dict[str, Any]], *, tenant_id: str = TENANT_ID) -> dict[str, int]:
    """Write the reified hyperedge. A second call leaves stored keys alone."""
    texts, activations, features = nodes_for(rows)
    held = {
        "Text": helix.existing_keys(tenant_id, HYPERGRAPH_LOAD, "Text"),
        "Activation": helix.existing_keys(tenant_id, HYPERGRAPH_LOAD, "Activation"),
        "Feature": helix.existing_keys(tenant_id, HYPERGRAPH_LOAD, "Feature"),
    }
    fresh = {
        "Text": [row for row in texts if row.entity_key not in held["Text"]],
        "Activation": [row for row in activations if row.entity_key not in held["Activation"]],
        "Feature": [row for row in features if row.entity_key not in held["Feature"]],
    }
    for kind, batch in fresh.items():
        helix.write_nodes(tenant_id, HYPERGRAPH_LOAD, batch)
        held[kind] = helix.existing_keys(tenant_id, HYPERGRAPH_LOAD, kind)
    of_facts = helix.existing_facts(tenant_id, HYPERGRAPH_LOAD, "Activation__of")
    fire_facts = helix.existing_facts(tenant_id, HYPERGRAPH_LOAD, "Activation__fires")
    linked = 0
    for row in rows:
        text_key, act_key, feat_key = _keys(row)
        source = held["Activation"].get(act_key)
        text = held["Text"].get(text_key)
        feature = held["Feature"].get(feat_key)
        of_key = f"{act_key}->{text_key}"
        fire_key = f"{act_key}->{feat_key}"
        if source is not None and text is not None and of_key not in of_facts:
            helix.write_edge(tenant_id, HYPERGRAPH_LOAD, "Activation__of", source, text, of_key)
            of_facts.add(of_key)
            linked += 1
        if source is not None and feature is not None and fire_key not in fire_facts:
            helix.write_edge(
                tenant_id,
                HYPERGRAPH_LOAD,
                "Activation__fires",
                source,
                feature,
                fire_key,
                extra=[_prop("feat_val", row.get("feat_val") or 0, "float")],
            )
            fire_facts.add(fire_key)
            linked += 1
    return {
        "texts": len(fresh["Text"]),
        "activations": len(fresh["Activation"]),
        "features": len(fresh["Feature"]),
        "edges": linked,
    }


def search_features(helix: Helix, query: str, *, tenant_id: str = TENANT_ID) -> list[dict[str, Any]]:
    body = {
        "request_type": "read",
        "query_name": "features",
        "query": {
            "read": {
                "entries": [
                    {
                        "query": {
                            "name": "features",
                            "root": {
                                "value_map": {
                                    "input": {
                                        "nodes_where": {
                                            "predicate": {
                                                "and": {
                                                    "predicates": [
                                                        _eq("$label", "Feature"),
                                                        _eq("foundry_load", HYPERGRAPH_LOAD),
                                                        _eq("project", "gaius"),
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
                "returns": ["features"],
            }
        },
    }
    nodes = helix.query(tenant_id, body).get("features") or []
    tokens = [part.lower() for part in query.split() if part]
    hits = []
    for node in nodes:
        label = str(node.get("label") or node.get("name") or "")
        if tokens and not all(token in label.lower() for token in tokens):
            continue
        hits.append(
            {
                "feature": str(node.get("entity_key") or ""),
                "label": label,
                "project": "gaius",
            }
        )
    return hits


_ = LOAD_ID
