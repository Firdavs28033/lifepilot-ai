from __future__ import annotations

from fastapi import Query

from app.core.config import Settings
from app.core.errors import NotFoundError
from tests.conftest import build_client


def _assert_error_shape(body: dict, code: str) -> None:
    assert set(body) == {"error"}
    assert body["error"]["code"] == code
    assert isinstance(body["error"]["message"], str)
    assert len(body["error"]["request_id"]) >= 8


def test_unknown_route_uses_standard_error_format(client) -> None:
    response = client.get("/does-not-exist")
    assert response.status_code == 404
    _assert_error_shape(response.json(), "not_found")


def test_method_not_allowed_uses_standard_error_format(client) -> None:
    response = client.post("/health/live")
    assert response.status_code == 405
    _assert_error_shape(response.json(), "method_not_allowed")


def test_app_error_is_mapped(settings: Settings) -> None:
    app, client = build_client(settings)

    @app.get("/_test/missing")
    async def missing() -> None:
        raise NotFoundError("Goal not found.")

    with client:
        response = client.get("/_test/missing")
    assert response.status_code == 404
    _assert_error_shape(response.json(), "not_found")
    assert response.json()["error"]["message"] == "Goal not found."


def test_validation_error_does_not_echo_input(settings: Settings) -> None:
    app, client = build_client(settings)

    @app.get("/_test/validate")
    async def validate(count: int = Query(...)) -> dict[str, int]:
        return {"count": count}

    with client:
        response = client.get("/_test/validate", params={"count": "my-private-note"})
    assert response.status_code == 422
    body = response.json()
    _assert_error_shape(body, "validation_error")
    assert body["error"]["details"][0]["field"] == "query.count"
    assert "my-private-note" not in response.text


def test_unhandled_exception_returns_generic_500(settings: Settings) -> None:
    app, client = build_client(settings)

    @app.get("/_test/boom")
    async def boom() -> None:
        raise RuntimeError("internal detail: user_email=alice@example.com")

    with client:
        response = client.get("/_test/boom", headers={"X-Request-ID": "trace-12345678"})
    assert response.status_code == 500
    body = response.json()
    _assert_error_shape(body, "internal_error")
    assert body["error"]["request_id"] == "trace-12345678"
    assert response.headers["X-Request-ID"] == "trace-12345678"
    assert "alice@example.com" not in response.text
    assert "internal detail" not in response.text


def test_unsafe_request_id_is_replaced(client) -> None:
    response = client.get("/health/live", headers={"X-Request-ID": "<script>alert(1)</script>"})
    assert response.headers["X-Request-ID"] != "<script>alert(1)</script>"
    assert response.headers["X-Request-ID"].isalnum()
