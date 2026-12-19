"""AI advice from any OpenAI-style chat API (NVIDIA's by default; OpenRouter and others work by
changing the settings), called only from this server, so the key never reaches a phone. The
models are tried in order: when one is busy or fails, the next is asked. When all fail it is
AdviceUnavailable, and the server's own rules answer instead."""

import json
import logging
import re
import time

import httpx

from ..config import get_settings
from . import http

log = logging.getLogger("bizable")

# One model may take up to a minute; all of them together must finish before the app gives up
# (90 s).
CALL_TIMEOUT = 60.0
DEADLINE = 75.0


class AdviceUnavailable(Exception):
    pass


def configured() -> bool:
    return bool(get_settings().ai_api_key) and bool(models())


DEFAULT_MODELS = "qwen/qwen4-35b-a3b"


def models() -> list[str]:
    """The models to try, in order. An empty AI_MODELS (as an env file may leave it) means the default."""
    names = [m.strip() for m in get_settings().ai_models.split(",") if m.strip()]
    return names or [DEFAULT_MODELS]


def short_name(model: str) -> str:
    """"qwen/qwen4-35b-a3b" -> "qwen4-35b-a3b"; "z-ai/glm-5.3:free" -> "glm-5.3"."""
    return model.split("/")[-1].split(":")[0]


def parse(text: str) -> dict | None:
    """The JSON object in a model's answer, which may sit in ``` fences or after some words."""
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text.strip(), flags=re.I)
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        answer = json.loads(text[start:end + 1])
    except ValueError:
        return None
    return answer if isinstance(answer, dict) else None


async def ask_json(system: str, user: str, max_tokens: int = 4000) -> tuple[dict, str]:
    """The first usable answer to [user] as a JSON object, and the model that gave it."""
    settings = get_settings()
    if not configured():
        raise AdviceUnavailable("no key")
    started = time.monotonic()
    for model in models():
        left = DEADLINE - (time.monotonic() - started)
        if left < 10:
            break
        body = {
            "model": model,
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "response_format": {"type": "json_object"},
            "temperature": 0.4,
            "max_tokens": max_tokens,
        }
        if settings.ai_no_thinking:
            # Qwen and similar think first by default: slower, and the thinking can use up the
            # whole answer before the JSON is written.
            body["chat_template_kwargs"] = {"enable_thinking": False}
        try:
            async with http.client(timeout=min(CALL_TIMEOUT, left)) as client:
                r = await client.post(
                    f"{settings.ai_base_url.rstrip('/')}/chat/completions",
                    headers={"Authorization": f"Bearer {settings.ai_api_key}", "Accept": "application/json",
                             "X-Title": "BizAble", "HTTP-Referer": settings.base_url},
                    json=body,
                )
        except httpx.HTTPError as e:
            log.warning("AI %s unreachable: %s", model, type(e).__name__)
            continue
        if r.status_code == 401:
            log.warning("AI key refused")
            raise AdviceUnavailable("bad key")
        if r.status_code != 200:
            # 429 busy, 402 no credit, 404 no such model, 5xx down: the next model.
            log.warning("AI %s answered %s", model, r.status_code)
            continue
        try:
            text = r.json()["choices"][0]["message"].get("content") or ""
        except (KeyError, IndexError, TypeError, ValueError):
            text = ""
        answer = parse(text)
        if answer is None:
            log.warning("AI %s answer was not JSON (%d chars)", model, len(text))
            continue
        return answer, model
    raise AdviceUnavailable("no model answered")
