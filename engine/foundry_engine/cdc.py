"""Write one RustFS table snapshot into a Foundry load.

The ontology agent does not write mapped rows. A sync lands a jsonl.gz
object in RustFS and tells this process, over ApplyDelta, which key
changed. This module reads that object and writes the rows Helix is
missing for the load.

A row already stored under the same entity_key is left as it is, so the
same notice can be delivered twice.
"""

from __future__ import annotations

import gzip
import json
import os
import subprocess
import urllib.error
import urllib.request
from dataclasses import dataclass

HELIX_URL = os.environ.get("HELIX_URL", "http://127.0.0.1:6969")
MC = os.environ.get(
    "FOUNDRY_MC",
    os.path.expanduser("~/local/src/wxs/signals/.devenv/profile/bin/mc"),
)

# Column on the snapshot, property on the type, Helix value kind.
# name_from is the property used as the node's display name.
TABLES: dict[str, dict] = {
    "inventory": {
        "type": "GpuSku",
        "key": "sku",
        "name": "label",
        "props": {
            "sku": ("sku", "string"),
            "label": ("label", "string"),
            "architecture": ("architecture", "string"),
            "vram_gb": ("vram_gb", "integer"),
            "gpu_count": ("gpu_count", "integer"),
            "cents_per_hour": ("cents_per_hour", "integer"),
        },
    },
    "vendors": {
        "type": "Vendor",
        "key": "id",
        "name": "name",
        "props": {
            "id": ("id", "string"),
            "name": ("name", "string"),
            "source_url": ("source", "string"),
            "known_details": ("known", "string"),
        },
    },
    "workflows": {
        "type": "Workflow",
        "key": "dag_id",
        "name": "dag_id",
        "props": {
            "dag_id": ("dag_id", "string"),
            "schedule": ("schedule", "string"),
            "latest_state": ("latest_state", "string"),
            "latest_run_id": ("latest_run_id", "string"),
            "paused": ("paused", "boolean"),
        },
    },
    "prospects": {
        "type": "Prospect",
        "key": "id",
        "name": "id",
        "props": {
            "id": ("id", "string"),
            "peer": ("peer", "string"),
            "kind": ("kind", "string"),
            "flow_name": ("flow_name", "string"),
            "run_id": ("run_id", "string"),
            "data_uri": ("data_uri", "string"),
            "quality": ("quality", "string"),
            "lineage": ("lineage", "string"),
            "delta": ("delta", "string"),
        },
    },
    "tracing/enriched/traces": {
        "type": "AgentTrace",
        "key": "trace_id",
        "name": "genus_label",
        "props": {
            "trace_id": ("trace_id", "string"),
            "session_id": ("session_id", "string"),
            "project": ("project", "string"),
            "genus_code": ("genus_code", "string"),
            "genus_label": ("genus_label", "string"),
            "text": ("text", "string"),
            "model": ("typesafe_model", "string"),
            "input_tokens": ("typesafe_input_tokens", "integer"),
            "output_tokens": ("typesafe_output_tokens", "integer"),
            "rel_margin_h": ("rel_margin_h", "float"),
        },
        "link": {
            "label": "AgentTrace__belongs_to",
            "to_type": "TraceManifest",
            "to_key": "snapshot_id",
        },
    },
    "tracing/enriched/manifest": {
        "type": "TraceManifest",
        "key": "snapshot_id",
        "name": "product_id",
        "props": {
            "product_id": ("product_id", "string"),
            "snapshot_id": ("snapshot_id", "string"),
            "iteration": ("iteration", "integer"),
            "rows": ("rows", "integer"),
            "sessions": ("sessions", "integer"),
            "models": ("models", "array"),
            "tau": ("tau", "float"),
            "baseline": ("baseline", "boolean"),
        },
    },
}


@dataclass(frozen=True)
class Row:
    type_name: str
    entity_key: str
    name: str
    props: list
    link_to: str | None = None


def rows_of(table: str, records: list[dict]) -> list[Row]:
    spec = TABLES.get(table)
    if spec is None:
        raise ValueError(f"no adapter for table {table}")
    out = []
    for record in records:
        key = record.get(spec["key"])
        if key is None or key == "":
            continue
        props = []
        for prop, (column, kind) in spec["props"].items():
            if column not in record or record[column] is None:
                continue
            props.append(_prop(prop, record[column], kind))
        display = record.get(spec["name"]) or key
        # The display column may already be the name property (Vendor.name).
        # Helix refuses a second assignment of the same property.
        if not any(item[0] == "name" for item in props):
            props.append(_prop("name", str(display), "string"))
        if not any(item[0] == "entity_key" for item in props):
            props.append(_prop("entity_key", str(key), "string"))
        link_to = None
        link = spec.get("link")
        if link is not None and record.get(link["to_key"]):
            link_to = str(record[link["to_key"]])
        out.append(Row(spec["type"], str(key), str(display), props, link_to))
    return out


def _prop(key: str, value, kind: str) -> list:
    if kind == "string":
        encoded = {"string": str(value)}
    elif kind == "integer":
        encoded = {"i64": int(value)}
    elif kind == "float":
        encoded = {"f64": float(value)}
    elif kind == "boolean":
        encoded = {"bool": bool(value)}
    elif kind == "array":
        # Helix's value enum is string_array, not a nested array of strings.
        encoded = {"string_array": [str(item) for item in value]}
    else:
        raise ValueError(kind)
    return [key, {"value": encoded}]


def read_snapshot(bucket: str, key: str) -> list[dict]:
    env = os.environ.copy()
    env.setdefault("RUSTFS_CLIENT_CONFIG_DIR", "/tmp/foundry-rustfs-mc")
    env.setdefault("RUSTFS_ADDRESS", "127.0.0.1:9010")
    env.setdefault("RUSTFS_ACCESS_KEY", "rustfsadmin")
    env.setdefault("RUSTFS_SECRET_KEY", "rustfsadmin")
    os.makedirs(env["RUSTFS_CLIENT_CONFIG_DIR"], exist_ok=True)
    proc = subprocess.run(
        [MC, "cat", f"local/{bucket}/{key}"],
        check=True,
        capture_output=True,
        env=env,
    )
    text = gzip.decompress(proc.stdout).decode()
    return [json.loads(line) for line in text.splitlines() if line.strip()]


class Helix:
    def __init__(self, url: str = HELIX_URL) -> None:
        self.url = url.rstrip("/") + "/v2/query"

    def query(self, tenant_id: str, body: dict) -> dict:
        data = json.dumps(body).encode()
        req = urllib.request.Request(
            self.url,
            data=data,
            headers={
                "content-type": "application/json",
                "X-Helix-Tenant-ID": tenant_id,
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                return json.loads(resp.read().decode())
        except urllib.error.HTTPError as err:
            detail = err.read().decode(errors="replace")
            raise RuntimeError(f"helix {err.code}: {detail}") from err

    def existing_keys(self, tenant_id: str, load_id: str, type_name: str) -> dict[str, int]:
        body = {
            "request_type": "read",
            "query_name": "held",
            "query": {
                "read": {
                    "entries": [
                        {
                            "query": {
                                "name": "held",
                                "root": {
                                    "value_map": {
                                        "input": {
                                            "nodes_where": {
                                                "predicate": {
                                                    "and": {
                                                        "predicates": [
                                                            _eq("$label", type_name),
                                                            _eq("foundry_load", load_id),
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
                    "returns": ["held"],
                }
            },
        }
        answer = self.query(tenant_id, body)
        found = {}
        for row in answer.get("held") or []:
            key = row.get("entity_key")
            node_id = row.get("$id")
            if key is not None and node_id is not None:
                found[str(key)] = int(node_id)
        return found

    def existing_facts(self, tenant_id: str, load_id: str, label: str) -> set[str]:
        body = {
            "request_type": "read",
            "query_name": "facts",
            "query": {
                "read": {
                    "entries": [
                        {
                            "query": {
                                "name": "facts",
                                "root": {
                                    "value_map": {
                                        "input": {
                                            "edges_where": {
                                                "predicate": {
                                                    "and": {
                                                        "predicates": [
                                                            _eq("$label", label),
                                                            _eq("foundry_load", load_id),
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
                    "returns": ["facts"],
                }
            },
        }
        answer = self.query(tenant_id, body)
        return {str(row["fact_key"]) for row in answer.get("facts") or [] if row.get("fact_key")}

    def write_nodes(self, tenant_id: str, load_id: str, rows: list[Row]) -> int:
        if not rows:
            return 0
        entries = []
        names = []
        for index, row in enumerate(rows):
            name = f"n{index}"
            names.append(name)
            props = list(row.props)
            props.append(_prop("foundry_load", load_id, "string"))
            entries.append(
                {
                    "query": {
                        "name": name,
                        "root": {"add_n": {"label": row.type_name, "properties": props}},
                    }
                }
            )
        self.query(
            tenant_id,
            {
                "request_type": "write",
                "query_name": "load_nodes",
                "query": {"write": {"entries": entries, "returns": names}},
            },
        )
        return len(rows)

    def write_edge(
        self,
        tenant_id: str,
        load_id: str,
        label: str,
        source_id: int,
        target_id: int,
        fact_key: str,
        extra: list | None = None,
    ) -> None:
        self.query(
            tenant_id,
            {
                "request_type": "write",
                "query_name": "load_edge",
                "query": {
                    "write": {
                        "entries": [
                            {
                                "query": {
                                    "name": "src",
                                    "root": {"nodes": {"reference": {"ids": [source_id]}}},
                                }
                            },
                            {
                                "query": {
                                    "name": "edge",
                                    "root": {
                                        "add_e": {
                                            "input": {"nodes": {"reference": {"var": "src"}}},
                                            "label": label,
                                            "to": {"ids": [target_id]},
                                            "properties": [
                                                _prop("foundry_load", load_id, "string"),
                                                _prop("fact_key", fact_key, "string"),
                                                _prop("provenance", "stated", "string"),
                                                *(extra or []),
                                            ],
                                        }
                                    },
                                }
                            },
                        ],
                        "returns": ["edge"],
                    }
                },
            },
        )


def _eq(prop: str, value: str) -> dict:
    return {
        "eq": {
            "left": {"property": prop},
            "right": {"constant": {"string": value}},
        }
    }


def apply_delta(tenant_id: str, load_id: str, table: str, bucket: str, key: str, helix: Helix | None = None) -> tuple[int, int]:
    spec = TABLES.get(table)
    if spec is None:
        raise ValueError(f"no adapter for table {table}")
    records = read_snapshot(bucket, key)
    rows = rows_of(table, records)
    graph = helix or Helix()
    held = graph.existing_keys(tenant_id, load_id, spec["type"])
    fresh = [row for row in rows if row.entity_key not in held]
    nodes = graph.write_nodes(tenant_id, load_id, fresh)
    edges = 0
    link = spec.get("link")
    if link is None:
        return nodes, edges
    sources = graph.existing_keys(tenant_id, load_id, spec["type"])
    targets = graph.existing_keys(tenant_id, load_id, link["to_type"])
    facts = graph.existing_facts(tenant_id, load_id, link["label"])
    for row in rows:
        fact_key = f"{row.entity_key}->{row.link_to}"
        if row.link_to is None or row.link_to not in targets or row.entity_key not in sources:
            continue
        if fact_key in facts:
            continue
        graph.write_edge(
            tenant_id,
            load_id,
            link["label"],
            sources[row.entity_key],
            targets[row.link_to],
            fact_key,
        )
        facts.add(fact_key)
        edges += 1
    return nodes, edges
