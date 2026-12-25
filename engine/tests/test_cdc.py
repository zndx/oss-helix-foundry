from foundry_engine.cdc import Row, rows_of


def test_inventory_row_keeps_typed_props_and_the_display_name():
    rows = rows_of(
        "inventory",
        [
            {
                "sku": "gpu_8x_b300_SXM6",
                "label": "8x B300 SXM6",
                "architecture": "Blackwell",
                "vram_gb": 288,
                "gpu_count": 8,
                "cents_per_hour": 5280,
                "captured_at": "2026-12-24T22:00:06+00:00",
            }
        ],
    )
    assert rows == [
        Row(
            "GpuSku",
            "gpu_8x_b300_SXM6",
            "8x B300 SXM6",
            [
                ["sku", {"value": {"string": "gpu_8x_b300_SXM6"}}],
                ["label", {"value": {"string": "8x B300 SXM6"}}],
                ["architecture", {"value": {"string": "Blackwell"}}],
                ["vram_gb", {"value": {"i64": 288}}],
                ["gpu_count", {"value": {"i64": 8}}],
                ["cents_per_hour", {"value": {"i64": 5280}}],
                ["name", {"value": {"string": "8x B300 SXM6"}}],
                ["entity_key", {"value": {"string": "gpu_8x_b300_SXM6"}}],
            ],
            None,
        )
    ]


def test_trace_row_points_at_its_manifest_and_encodes_a_string_array():
    manifest = rows_of(
        "tracing/enriched/manifest",
        [
            {
                "product_id": "optagent.tracing.enriched",
                "snapshot_id": "snap-1",
                "iteration": 1,
                "rows": 12,
                "sessions": 8,
                "models": ["jev-1.14.0"],
                "tau": 0.1,
                "baseline": True,
            }
        ],
    )
    assert manifest[0].type_name == "TraceManifest"
    assert manifest[0].entity_key == "snap-1"
    assert ["models", {"value": {"string_array": ["jev-1.14.0"]}}] in manifest[0].props
    assert ["baseline", {"value": {"bool": True}}] in manifest[0].props
    assert ["tau", {"value": {"f64": 0.1}}] in manifest[0].props

    traces = rows_of(
        "tracing/enriched/traces",
        [{"trace_id": "t-1", "genus_label": "Quality", "snapshot_id": "snap-1"}],
    )
    assert traces[0].link_to == "snap-1"
    assert traces[0].name == "Quality"


def test_vendor_name_is_assigned_once():
    rows = rows_of("vendors", [{"id": "colfax", "name": "Colfax", "source": "https://www.colfax-intl.com/", "known": "pages"}])
    names = [item for item in rows[0].props if item[0] == "name"]
    assert names == [["name", {"value": {"string": "Colfax"}}]]


def test_a_row_without_its_key_is_skipped():
    assert rows_of("vendors", [{"name": "No id"}]) == []


def test_an_unknown_table_is_refused():
    try:
        rows_of("not-a-table", [])
    except ValueError as exc:
        assert "not-a-table" in str(exc)
    else:
        raise AssertionError("expected ValueError")
