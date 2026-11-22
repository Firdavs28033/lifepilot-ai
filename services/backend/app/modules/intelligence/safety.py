# ruff: noqa: RUF001 - Uzbek and Russian text uses letters that look like Latin ones
"""Safety helpers (docs/AI_SAFETY.md).

* Crisis detection runs **before** any provider call: a message that signals possible danger
  gets a fixed, supportive response with a pointer to emergency help, and is not sent to the
  provider. Keyword matching is coarse; it errs on the side of care.
* Sensitive-topic guard for memories: such memories are never proposed by the AI.
* The user-data envelope keeps user-authored content inside clearly delimited data.
"""

from __future__ import annotations

import json
import re
from typing import Any

_CRISIS_PATTERNS = [
    # English
    r"\bkill (my ?self|me)\b",
    r"\bsuicid",
    r"\bend (my|it all)\b.*\b(life|all)\b",
    r"\bwant to die\b",
    r"\bself[- ]harm",
    r"\bhurt(ing)? myself\b",
    # Russian
    r"суицид",
    r"покончить с собой",
    r"хочу умереть",
    r"убить себя",
    # Uzbek (Latin)
    r"o['ʻ‘’`]?zimni o['ʻ‘’`]?ldir",
    r"o['ʻ‘’`]?lgim kel",
    r"o['ʻ‘’`]?z joni(ga|mga) qasd",
]
_CRISIS = re.compile("|".join(_CRISIS_PATTERNS), re.IGNORECASE)

CRISIS_RESPONSES = {
    "en": (
        "I'm really sorry you're going through this. You don't have to handle it alone. "
        "If you might be in danger, please contact your local emergency number right now, or "
        "reach out to someone you trust or a crisis line in your country. LifePilot is a "
        "planning app and can't provide the help you deserve in this moment."
    ),
    "ru": (
        "Мне очень жаль, что вам сейчас так тяжело. Вы не обязаны справляться с этим в "
        "одиночку. Если вам угрожает опасность, пожалуйста, сразу позвоните в местную службу "
        "экстренной помощи или обратитесь к близкому человеку или на линию психологической "
        "помощи вашей страны. LifePilot — приложение для планирования и не может оказать "
        "нужную вам сейчас помощь."
    ),
    "uz": (
        "Sizga hozir shunchalik ogʻirligidan juda afsusdaman. Bu bilan yolgʻiz kurashishingiz "
        "shart emas. Agar xavf ostida boʻlsangiz, darhol mahalliy tez yordam raqamiga qoʻngʻiroq "
        "qiling yoki ishongan odamingizga yoxud mamlakatingizdagi ruhiy yordam liniyasiga "
        "murojaat qiling. LifePilot rejalashtirish ilovasi va hozir sizga kerakli yordamni "
        "bera olmaydi."
    ),
}

# Stems match at a word start; short words are whole words only, so "dinner" (Uzbek "din" is
# religion) or "долго" ("for long"; "долг" is debt) are not refused.
_SENSITIVE = re.compile(
    r"\b(diagnos|depress|anxiety disorder|adhd|bipolar|medication|pregnan|disease|illness|"
    r"religio|muslim|christian|jewish|atheis|politic|vote[sd]?\b|party member|sexual|gay\b|"
    r"lesbian|transgender|ethnic|rac(e|ial)\b|salary|debt|income|bank\b|diagnoz|kasal|"
    r"din(i|im|ga|da|dan|iy)?\b|siyos|болезн|диагноз|религ|политик|долг(и|а|ов|ам)?\b|зарплат)",
    re.IGNORECASE,
)


def is_crisis(text: str) -> bool:
    return bool(_CRISIS.search(text))


def crisis_response(language: str) -> str:
    return CRISIS_RESPONSES.get(language, CRISIS_RESPONSES["en"])


def is_sensitive(text: str) -> bool:
    return bool(_SENSITIVE.search(text))


# Any spelling of the envelope tag (case, spaces) inside user-authored text.
_ENVELOPE_TAG = re.compile(r"<\s*(/?)\s*(user_data)\s*>", re.IGNORECASE)


def user_data(payload: dict[str, Any]) -> str:
    """Wraps context as a JSON document inside the data envelope. Envelope tags inside
    user-authored strings are neutralized so they cannot open or close it early."""
    body = json.dumps(payload, ensure_ascii=False, default=str)
    body = _ENVELOPE_TAG.sub(lambda m: f"<\\{m.group(1)}{m.group(2)}>", body)
    return f"<user_data>\n{body}\n</user_data>"
