from foundry_engine.components import catalog, product_up


def test_catalog_probes_each_published_component(monkeypatch):
    monkeypatch.setenv("FOUNDRY_SITE_URL", "http://site.test")
    monkeypatch.setenv("FOUNDRY_API_URL", "http://api.test")
    monkeypatch.setenv("FOUNDRY_ONTOLOGY_AGENT_URL", "http://agent.test")
    seen: list[str] = []

    def transport(url: str) -> int:
        seen.append(url)
        if url == "http://agent.test":
            raise OSError("refused")
        if url == "http://site.test":
            return 500
        return 401

    items = {item.id: item for item in catalog(transport)}
    assert seen == ["http://site.test", "http://api.test", "http://agent.test"]
    assert items["site"].healthy is False
    assert items["site"].detail == "HTTP 500"
    assert items["api"].healthy is True
    assert items["api"].detail == "HTTP 401"
    assert items["ontology-agent"].healthy is False
    assert items["ontology-agent"].detail == "not answering"
    assert items["founder"].healthy is True
    assert items["founder"].target == "http://api.test"
    assert items["founder"].detail == "Served by the API."
    assert product_up(list(items.values())) is True


def test_unconfigured_agent_is_honest(monkeypatch):
    monkeypatch.setenv("FOUNDRY_SITE_URL", "")
    monkeypatch.setenv("FOUNDRY_API_URL", "")
    monkeypatch.delenv("FOUNDRY_ONTOLOGY_AGENT_URL", raising=False)

    def transport(url: str) -> int:
        raise AssertionError(url)

    items = {item.id: item for item in catalog(transport)}
    assert items["site"].detail == "The site URL is not set."
    assert items["api"].detail == "The API URL is not set."
    assert items["ontology-agent"].healthy is True
    assert items["ontology-agent"].detail.startswith("This process serves ontology_agent")
    assert items["founder"].healthy is False
    assert product_up(list(items.values())) is False


def test_timeout_is_not_healthy(monkeypatch):
    monkeypatch.setenv("FOUNDRY_SITE_URL", "http://site.test")
    monkeypatch.setenv("FOUNDRY_API_URL", "")
    monkeypatch.setenv("FOUNDRY_ONTOLOGY_AGENT_URL", "")

    def transport(url: str) -> int:
        raise TimeoutError

    items = {item.id: item for item in catalog(transport)}
    assert items["site"].detail == "timed out"
    assert items["site"].healthy is False
