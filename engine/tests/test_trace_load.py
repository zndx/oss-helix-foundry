"""Gaius cycle rows become project-scoped trace nodes."""

from foundry_engine.trace_load import hits_from, trace_records


def test_other_products_are_not_loaded():
    records = trace_records(
        [
            {
                "product_id": "gaius.cognition.cycle",
                "tx_id": "tx-1",
                "agent": "thought-0",
                "message": "A pattern thought recorded so Foundry can resurface it.",
                "quality": "pattern",
            },
            {
                "product_id": "gaius.prospects.corpus",
                "tx_id": "tx-2",
                "agent": "gaius-prospects",
                "message": "not a cycle",
            },
        ],
        [{"t": "tx-1", "a": "thought_type.thought-0", "v": "pattern"}],
    )
    assert len(records) == 1
    assert records[0]["thought_type"] == "pattern"
    assert records[0]["project"] == "gaius"
    assert records[0]["trace_id"] == "tx-1/thought-0"


def test_search_keeps_only_the_gaius_project():
    nodes = [
        {
            "project": "gaius",
            "text": "A pattern thought recorded so Foundry can resurface it.",
            "trace_id": "tx-1/thought-0",
            "thought_type": "pattern",
            "genus_label": "AGENT",
        },
        {
            "project": "signals",
            "text": "A pattern thought recorded so Foundry can resurface it.",
            "trace_id": "tx-9/thought-0",
            "thought_type": "pattern",
        },
    ]
    hits = hits_from(nodes, "pattern thought", project="gaius")
    assert [hit["tx_id"] for hit in hits] == ["tx-1"]
