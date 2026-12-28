from foundry_engine.hypergraph import load_hypergraph, nodes_for


def test_one_firing_is_text_activation_and_feature():
    texts, activations, features = nodes_for(
        [
            {
                "text_id": 7,
                "ts_ns": 100,
                "pos": 0,
                "layer": 0,
                "feature_idx": 3,
                "feat_val": 0.8,
                "ref": "01a2ba74-2e16-7350-9044-4a3c34713507",
                "label": "raft mention",
                "thought_type": "pattern",
            }
        ]
    )
    assert texts[0].type_name == "Text"
    assert texts[0].name == "pattern"
    assert len(activations) == 1
    assert features[0].name == "raft mention"
    assert features[0].entity_key == "0/3"


class _Graph:
    def __init__(self):
        self.nodes = []
        self.edges = []
        self._next = 1
        self.ids = {}

    def existing_keys(self, _tenant, _load, type_name):
        return {key: node_id for (kind, key), node_id in self.ids.items() if kind == type_name}

    def existing_facts(self, _tenant, _load, label):
        return {fact for kind, _src, _dst, fact, _extra in self.edges if kind == label}

    def write_nodes(self, _tenant, _load, rows):
        for row in rows:
            self.ids[(row.type_name, row.entity_key)] = self._next
            self._next += 1
            self.nodes.append(row)
        return len(rows)

    def write_edge(self, _tenant, _load, label, source, target, fact, extra=None):
        self.edges.append((label, source, target, fact, extra))


def test_load_links_the_activation_to_the_text_and_the_feature():
    graph = _Graph()
    row = {
        "text_id": 7,
        "ts_ns": 100,
        "pos": 0,
        "layer": 0,
        "feature_idx": 3,
        "feat_val": 0.8,
        "ref": "01a2ba74-2e16-7350-9044-4a3c34713507",
        "label": "raft mention",
        "thought_type": "pattern",
    }
    first = load_hypergraph(graph, [row])
    second = load_hypergraph(graph, [row])
    assert first == {"texts": 1, "activations": 1, "features": 1, "edges": 2}
    assert second == {"texts": 0, "activations": 0, "features": 0, "edges": 0}
    labels = [edge[0] for edge in graph.edges]
    assert labels == ["Activation__of", "Activation__fires"]
