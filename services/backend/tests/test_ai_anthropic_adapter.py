"""Anthropic adapter, offline: an injected stand-in client replaces the SDK's HTTP layer, so these
tests check request building and error mapping without a key, a network or any paid call.
They do not prove the live API behaves this way (see docs/AI_PROVIDER_SETUP.md §4)."""

from __future__ import annotations

import asyncio
import json
from types import SimpleNamespace
from typing import Any

import anthropic
import httpx2
import pytest
from pydantic import SecretStr

from app.modules.intelligence.gateway import AIMessage, AIRequest, ProviderError
from app.modules.intelligence.providers.anthropic import AnthropicProvider
from tests.conftest import make_settings

_REQ = httpx2.Request("POST", "https://api.invalid/v1/messages")


def _status_error(cls: type[anthropic.APIStatusError], code: int) -> anthropic.APIStatusError:
    return cls("error", response=httpx2.Response(code, request=_REQ), body=None)


def _response(text: str, stop_reason: str = "end_turn") -> SimpleNamespace:
    return SimpleNamespace(
        id="msg_test",
        model="answering-model",
        stop_reason=stop_reason,
        content=[SimpleNamespace(type="text", text=text)],
        usage=SimpleNamespace(input_tokens=120, output_tokens=30),
    )


class _Messages:
    def __init__(self, outcome: Any) -> None:
        self.outcome = outcome
        self.calls: list[dict[str, Any]] = []

    async def create(self, **params: Any) -> Any:
        self.calls.append(params)
        if isinstance(self.outcome, BaseException):
            raise self.outcome
        return self.outcome


class _Client:
    def __init__(self, outcome: Any) -> None:
        self.messages = _Messages(outcome)
        self.beta = SimpleNamespace(messages=_Messages(outcome))


def _provider(outcome: Any, **settings: Any) -> tuple[AnthropicProvider, _Client]:
    client = _Client(outcome)
    s = make_settings(
        ai_enabled=True,
        ai_provider="anthropic",
        ai_api_key=SecretStr("test-placeholder-not-a-key"),
        **{"ai_model": "configured-model", **settings},
    )
    return AnthropicProvider(s, client=client), client  # type: ignore[arg-type]


def _request(schema: bool = True, tier: str = "standard") -> AIRequest:
    return AIRequest(
        system="system text",
        messages=[AIMessage("user", "hello")],
        max_output_tokens=500,
        json_schema={"type": "object"} if schema else None,
        tier=tier,  # type: ignore[arg-type]
    )


def _run(provider: AnthropicProvider, request: AIRequest) -> Any:
    return asyncio.run(provider.generate(request))


def test_structured_output_is_requested_and_parsed() -> None:
    provider, client = _provider(_response(json.dumps({"reply": "ok"})))
    result = _run(provider, _request())
    call = client.messages.calls[0]
    assert call["model"] == "configured-model"
    assert call["max_tokens"] == 500
    assert call["output_config"] == {
        "format": {"type": "json_schema", "schema": {"type": "object"}}
    }
    assert result.parsed == {"reply": "ok"}
    assert (result.model, result.input_tokens, result.output_tokens) == ("answering-model", 120, 30)
    assert client.beta.messages.calls == []  # no fallback beta for this model


def test_light_tier_uses_the_light_model_and_fallback_beta_when_supported() -> None:
    provider, client = _provider(
        _response("{}"), ai_light_model="claude-sonnet-5-5", ai_provider_fallbacks=True
    )
    _run(provider, _request(tier="light"))
    call = client.beta.messages.calls[0]
    assert call["model"] == "claude-sonnet-5-5"
    assert call["betas"] == ["server-side-fallback-2026-07-01"]
    assert call["fallbacks"] == "default"


def test_fallbacks_can_be_turned_off() -> None:
    provider, client = _provider(
        _response("{}"), ai_model="claude-opus-5-5", ai_provider_fallbacks=False
    )
    _run(provider, _request())
    assert client.beta.messages.calls == [] and len(client.messages.calls) == 1


@pytest.mark.parametrize(
    ("outcome", "kind"),
    [
        (_response("{}", stop_reason="refusal"), "refused"),
        (_response('{"reply": "cut', stop_reason="max_tokens"), "invalid_output"),
        (_response("not json"), "invalid_output"),
        (anthropic.APITimeoutError(request=_REQ), "timeout"),
        (_status_error(anthropic.RateLimitError, 429), "rate_limited"),
        (_status_error(anthropic.AuthenticationError, 401), "auth"),
        (_status_error(anthropic.BadRequestError, 400), "bad_request"),
        (_status_error(anthropic.InternalServerError, 500), "unavailable"),
        (anthropic.APIConnectionError(request=_REQ), "unavailable"),
    ],
)
def test_outcomes_map_to_normalized_errors(outcome: Any, kind: str) -> None:
    provider, _ = _provider(outcome)
    with pytest.raises(ProviderError) as err:
        _run(provider, _request())
    assert err.value.kind == kind


def test_missing_key_or_model_is_not_configured() -> None:
    s = make_settings(ai_enabled=True, ai_provider="anthropic", ai_model=None)
    with pytest.raises(ProviderError) as err:
        AnthropicProvider(s, client=_Client(None))  # type: ignore[arg-type]
    assert err.value.kind == "not_configured"
