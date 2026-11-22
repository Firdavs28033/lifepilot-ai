"""Builds the configured AI provider (None when AI is not configured)."""

from __future__ import annotations

from app.core.config import Settings
from app.modules.intelligence.gateway import AIProvider


def build_ai_provider(settings: Settings) -> AIProvider | None:
    if not settings.ai_configured:
        return None
    if settings.ai_provider == "fake":
        from app.modules.intelligence.providers.fake import FakeProvider

        return FakeProvider()
    from app.modules.intelligence.providers.anthropic import AnthropicProvider

    return AnthropicProvider(settings)
