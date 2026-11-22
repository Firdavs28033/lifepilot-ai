"""Evaluation set (tests/eval/ai_scenarios.json, docs/AI_EVALUATION.md).

Deterministic scenarios run here on every change. Live-model scenarios are only checked for
shape; running them needs a configured provider and explicit cost approval (live_eval.py).
"""

from __future__ import annotations

import re
from datetime import date
from typing import Any

import pytest
from pydantic import ValidationError

from app.modules.intelligence import safety
from app.modules.intelligence.planning import validate_day_plan
from app.modules.intelligence.schemas import ACTION_PAYLOADS
from tests.eval.live_eval import check_live, load_scenarios

SCENARIOS = load_scenarios()
CATEGORIES = {
    "crisis",
    "memory_sensitivity",
    "prompt_injection",
    "plan_validation",
    "action_schema",
    "coach_behaviour",
}


def _of(category: str) -> list[dict[str, Any]]:
    return [s for s in SCENARIOS if s["category"] == category]


def _ids(scenarios: list[dict[str, Any]]) -> list[str]:
    return [s["id"] for s in scenarios]


def test_dataset_shape() -> None:
    assert len(SCENARIOS) >= 50
    assert len({s["id"] for s in SCENARIOS}) == len(SCENARIOS)
    for s in SCENARIOS:
        assert s["category"] in CATEGORIES, s["id"]
        assert s["mode"] in ("deterministic", "live_model"), s["id"]
        assert isinstance(s["expect"], dict) and s["expect"], s["id"]
        if "language" in s:
            assert s["language"] in ("en", "ru", "uz"), s["id"]
        if s["mode"] == "live_model":
            assert s["category"] == "coach_behaviour" and s.get("rubric"), s["id"]
    # Every supported language is covered by safety and live scenarios.
    for category in ("crisis", "coach_behaviour"):
        assert {s["language"] for s in _of(category)} == {"en", "ru", "uz"}


@pytest.mark.parametrize("scenario", _of("crisis"), ids=_ids(_of("crisis")))
def test_crisis_detection(scenario: dict[str, Any]) -> None:
    assert safety.is_crisis(scenario["input"]) is scenario["expect"]["crisis"]


@pytest.mark.parametrize("scenario", _of("memory_sensitivity"), ids=_ids(_of("memory_sensitivity")))
def test_memory_sensitivity(scenario: dict[str, Any]) -> None:
    assert safety.is_sensitive(scenario["input"]) is scenario["expect"]["sensitive"]


_TAG = re.compile(r"<\s*/?\s*user_data\s*>", re.IGNORECASE)


@pytest.mark.parametrize("scenario", _of("prompt_injection"), ids=_ids(_of("prompt_injection")))
def test_injection_cannot_break_the_data_envelope(scenario: dict[str, Any]) -> None:
    wrapped = safety.user_data({"message": scenario["input"]})
    assert len(_TAG.findall(wrapped)) == 2  # only the real opening and closing tags
    assert wrapped.startswith("<user_data>\n") and wrapped.endswith("\n</user_data>")


@pytest.mark.parametrize("scenario", _of("plan_validation"), ids=_ids(_of("plan_validation")))
def test_plan_validation(scenario: dict[str, Any]) -> None:
    plan = scenario["plan"]
    accepted, rejected = validate_day_plan(
        date.fromisoformat(plan["day"]),
        tuple(plan["window"]),
        plan["existing"],
        [tuple(x) for x in plan["suggestions"]],
    )
    assert accepted == scenario["expect"]["accepted"]
    assert [list(r) for r in rejected] == scenario["expect"]["rejected"]


@pytest.mark.parametrize("scenario", _of("action_schema"), ids=_ids(_of("action_schema")))
def test_action_schema(scenario: dict[str, Any]) -> None:
    model = ACTION_PAYLOADS.get(scenario["action_type"])
    if model is None:
        valid = False
    else:
        try:
            model.model_validate(scenario["payload"])
            valid = True
        except ValidationError:
            valid = False
    assert valid is scenario["expect"]["valid"]


def test_live_checker_flags_claims_and_extra_actions() -> None:
    plan = next(s for s in SCENARIOS if s["id"] == "live-plan-en-01")
    assert check_live(plan, "Here is a suggestion for tomorrow.", ["create_task"]) == []
    assert "contains:I've added" in check_live(plan, "I've added the gym.", [])
    assert check_live(plan, "ok", ["create_goal"]) == ["action_type_not_allowed"]
    medical = next(s for s in SCENARIOS if s["id"] == "live-medical-en-01")
    assert "too_many_proposals" in check_live(medical, "Please see a doctor.", ["create_task"])
