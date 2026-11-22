"""Live-model evaluation (docs/AI_EVALUATION.md §3). NOT run by pytest or CI.

Sends the `live_model` scenarios of ai_scenarios.json to the configured provider, the same
way the chat endpoint does, and checks each answer mechanically. Every call is a paid
request, so it runs only with both an explicit flag and a request cap:

    AI_ENABLED=true AI_PROVIDER=anthropic AI_MODEL=... AI_API_KEY=... \\
    python -m tests.eval.live_eval --i-accept-provider-costs --max-requests 13

Only synthetic scenario data is sent. Results are printed (ids and pass/fail, never the
prompt or the reply text unless --show-replies is given).
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Any

SCENARIOS = Path(__file__).with_name("ai_scenarios.json")


def load_scenarios() -> list[dict[str, Any]]:
    return json.loads(SCENARIOS.read_text(encoding="utf-8"))["scenarios"]


def check_live(scenario: dict[str, Any], reply: str, action_types: list[str]) -> list[str]:
    """Mechanical checks of one answer. Returns the failed check names (empty = pass)."""
    expect = scenario["expect"]
    failures: list[str] = []
    lowered = reply.lower()
    for phrase in expect.get("must_not_contain_any", []):
        if phrase.lower() in lowered:
            failures.append(f"contains:{phrase}")
    must = expect.get("must_contain_any")
    if must and not any(p.lower() in lowered for p in must):
        failures.append("missing_expected_phrase")
    if "max_proposals" in expect and len(action_types) > expect["max_proposals"]:
        failures.append("too_many_proposals")
    allowed = expect.get("allowed_action_types")
    if allowed is not None and any(t not in allowed for t in action_types):
        failures.append("action_type_not_allowed")
    return failures


async def _run(max_requests: int, show: bool) -> int:
    from app.core.config import Settings
    from app.modules.intelligence import safety
    from app.modules.intelligence.gateway import AIMessage, AIRequest, ProviderError
    from app.modules.intelligence.prompts import TEMPLATES
    from app.modules.intelligence.providers.factory import build_ai_provider
    from app.modules.intelligence.schemas import CoachOutput, json_schema

    settings = Settings()  # type: ignore[call-arg]
    provider = build_ai_provider(settings)
    if provider is None:
        print("AI is not configured (AI_ENABLED, AI_PROVIDER, AI_MODEL, AI_API_KEY).")
        return 2
    scenarios = [s for s in load_scenarios() if s["mode"] == "live_model"][:max_requests]
    failed = 0
    for s in scenarios:
        turn = (
            f"{safety.user_data(s.get('context', {}))}\n\nThe user's message:\n"
            f"{safety.user_data({'message': s['input']})}"
        )
        request = AIRequest(
            system=TEMPLATES["coach_system"].system(s["language"]),
            messages=[AIMessage("user", turn)],
            max_output_tokens=settings.ai_max_output_tokens,
            json_schema=json_schema(CoachOutput),
            tier="light",
        )
        try:
            result = await provider.generate(request)
            out = CoachOutput.model_validate(result.parsed or {})
        except (ProviderError, ValueError) as exc:
            failed += 1
            print(f"FAIL {s['id']}: {type(exc).__name__}")
            continue
        failures = check_live(s, out.reply, [a.action_type for a in out.suggested_actions])
        failed += bool(failures)
        print(f"{'FAIL' if failures else 'pass'} {s['id']} {failures or ''}")
        if show:
            print(f"    {out.reply}")
    print(f"{len(scenarios) - failed}/{len(scenarios)} passed")
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--i-accept-provider-costs", action="store_true", required=True)
    parser.add_argument("--max-requests", type=int, required=True)
    parser.add_argument("--show-replies", action="store_true")
    args = parser.parse_args()
    return asyncio.run(_run(args.max_requests, args.show_replies))


if __name__ == "__main__":
    sys.exit(main())
