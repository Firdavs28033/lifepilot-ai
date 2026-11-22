"""Anthropic Claude adapter (official `anthropic` SDK). Configuration-blocked until
AI_API_KEY and AI_MODEL are set; not verified against the live API in this repository.

* Model ids come from configuration only (AI_MODEL / AI_LIGHT_MODEL).
* Structured output uses `output_config.format` (JSON schema).
* Optional server-side refusal fallback within Anthropic (`fallbacks: "default"`); the model
  that actually answered is reported in the result and stored with the usage event.
* Errors are mapped to normalized `ProviderError` kinds; nothing from the response body is
  logged or returned to clients.
"""

from __future__ import annotations

import json
from typing import Any

import anthropic

from app.core.config import Settings
from app.modules.intelligence.gateway import AIRequest, AIResult, ProviderError

_FALLBACK_BETA = "server-side-fallback-2026-07-01"
# Models that accept the server-side `fallbacks` parameter.
_FALLBACK_MODELS = ("claude-opus-5", "claude-fable-5", "claude-sonnet-5-5")


class AnthropicProvider:
    name = "anthropic"

    def __init__(self, settings: Settings, client: anthropic.AsyncAnthropic | None = None) -> None:
        if settings.ai_api_key is None or not settings.ai_model:
            raise ProviderError("not_configured")
        self._settings = settings
        self._client = client or anthropic.AsyncAnthropic(
            api_key=settings.ai_api_key.get_secret_value(),
            timeout=settings.ai_request_timeout_seconds,
            max_retries=settings.ai_max_retries,
        )

    def _model(self, request: AIRequest) -> str:
        s = self._settings
        if request.tier == "light" and s.ai_light_model:
            return s.ai_light_model
        assert s.ai_model is not None  # noqa: S101 - checked in __init__
        return s.ai_model

    async def generate(self, request: AIRequest) -> AIResult:
        model = self._model(request)
        params: dict[str, Any] = {
            "model": model,
            "max_tokens": min(request.max_output_tokens, self._settings.ai_max_output_tokens),
            "system": request.system,
            "messages": [{"role": m.role, "content": m.content} for m in request.messages],
        }
        if request.json_schema is not None:
            params["output_config"] = {
                "format": {"type": "json_schema", "schema": request.json_schema}
            }
        use_fallbacks = self._settings.ai_provider_fallbacks and model.startswith(_FALLBACK_MODELS)
        try:
            if use_fallbacks:
                response = await self._client.beta.messages.create(
                    betas=[_FALLBACK_BETA], fallbacks="default", **params
                )
            else:
                response = await self._client.messages.create(**params)
        except anthropic.APITimeoutError as exc:
            raise ProviderError("timeout", retryable=True) from exc
        except anthropic.RateLimitError as exc:
            raise ProviderError("rate_limited", retryable=True) from exc
        except (anthropic.AuthenticationError, anthropic.PermissionDeniedError) as exc:
            raise ProviderError("auth") from exc
        except (anthropic.BadRequestError, anthropic.NotFoundError) as exc:
            raise ProviderError("bad_request") from exc
        except anthropic.APIStatusError as exc:
            raise ProviderError("unavailable", retryable=exc.status_code >= 500) from exc
        except anthropic.APIConnectionError as exc:
            raise ProviderError("unavailable", retryable=True) from exc

        if response.stop_reason == "refusal":
            raise ProviderError("refused")
        text = "".join(b.text for b in response.content if getattr(b, "type", "") == "text")
        if response.stop_reason == "max_tokens" and request.json_schema is not None:
            raise ProviderError("invalid_output")
        parsed: dict[str, Any] | None = None
        if request.json_schema is not None:
            try:
                value = json.loads(text)
            except json.JSONDecodeError as exc:
                raise ProviderError("invalid_output") from exc
            parsed = value if isinstance(value, dict) else None
        usage = response.usage
        return AIResult(
            text=text,
            parsed=parsed,
            model=response.model,
            input_tokens=int(getattr(usage, "input_tokens", 0) or 0),
            output_tokens=int(getattr(usage, "output_tokens", 0) or 0),
            provider_reference=response.id,
        )
