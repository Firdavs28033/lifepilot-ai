from __future__ import annotations

from app.core.config import Environment
from tests.conftest import build_client, make_settings


def test_info_returns_minimal_metadata(client) -> None:
    response = client.get("/api/v1/info")
    assert response.status_code == 200
    assert response.json() == {
        "name": "LifePilot AI",
        "version": "0.1.0-test",
        "api_version": "v1",
    }


def test_info_does_not_expose_configuration(client) -> None:
    body = client.get("/api/v1/info").text.lower()
    for fragment in ("postgres", "redis", "127.0.0.1", "password", "environment"):
        assert fragment not in body


def test_api_docs_enabled_outside_production(client) -> None:
    assert client.get("/openapi.json").status_code == 200


def test_api_docs_disabled_in_production() -> None:
    _, client = build_client(
        make_settings(
            app_env=Environment.PRODUCTION, email_transport="disabled", rate_limit_backend="redis"
        )
    )
    with client:
        assert client.get("/docs").status_code == 404
        assert client.get("/openapi.json").status_code == 404
