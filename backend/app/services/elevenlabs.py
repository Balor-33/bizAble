"""ElevenLabs speech to text (Scribe) and text to speech, called only from this server, so the
API key never reaches a phone. Any failure is SpeechUnavailable: the app then uses its own
on-phone models, so a slow or missing ElevenLabs never stops the owner."""

import logging
import re
from collections import OrderedDict

import httpx

from ..config import get_settings
from . import http

log = logging.getLogger("bizable")

BASE = "https://api.elevenlabs.io/v1"
# The app gives up on the server after about 10 seconds; finish before that.
TIMEOUT = 9.0
# Scribe's codes; anything else is left for Scribe to detect.
LANGUAGES = {"ne": "nep", "en": "eng"}


class SpeechUnavailable(Exception):
    pass


def configured() -> bool:
    return bool(get_settings().elevenlabs_api_key)


# Words the shop says that a speech model would not know (its product names), at most
# this many; past 100 ElevenLabs bills each request as at least 20 seconds.
MAX_KEYTERMS = 60


async def transcribe(
    audio: bytes, filename: str, content_type: str, language: str | None, keyterms: list[str] | None = None
) -> str:
    """The words in [audio]. [language] "ne" or "en", or None to let ElevenLabs tell which
    (an owner may speak Nepali with the app in English, or the other way round)."""
    settings = get_settings()
    if not settings.elevenlabs_api_key:
        raise SpeechUnavailable("no key")
    data: dict[str, str | list[str]] = {"model_id": settings.elevenlabs_stt_model, "tag_audio_events": "false"}
    if language in LANGUAGES:
        data["language_code"] = LANGUAGES[language]
    terms = _keyterms(keyterms or [])
    if terms:
        data["keyterms"] = terms

    async def send(fields: dict) -> httpx.Response:
        async with http.client(timeout=TIMEOUT) as client:
            return await client.post(
                f"{BASE}/speech-to-text",
                headers={"xi-api-key": settings.elevenlabs_api_key},
                data=fields,
                files={"file": (filename, audio, content_type)},
            )

    try:
        r = await send(data)
        if r.status_code in (400, 422) and terms:
            # The words are only a hint: if they are refused, hear it without them.
            log.warning("ElevenLabs refused the key terms (%s); trying without them", r.status_code)
            r = await send({k: v for k, v in data.items() if k != "keyterms"})
    except httpx.HTTPError as e:
        raise SpeechUnavailable(type(e).__name__) from e
    if r.status_code != 200:
        log.warning("ElevenLabs speech to text answered %s", r.status_code)
        raise SpeechUnavailable(f"status {r.status_code}")
    return str(r.json().get("text") or "").strip()


def _keyterms(words: list[str]) -> list[str]:
    """Product names fit to ElevenLabs' rules: up to 50 characters and 5 words, none of
    < > { } [ ] \\, no repeats."""
    out: list[str] = []
    for w in words:
        w = re.sub(r"[<>{}\[\]\\]", " ", w)
        w = " ".join(w.split()[:5])[:50].strip()
        if len(w) >= 2 and w.lower() not in (o.lower() for o in out):
            out.append(w)
        if len(out) >= MAX_KEYTERMS:
            break
    return out


# The app's questions are a small fixed set ("What is the customer's mobile number?"), so
# each is made once and reused instead of paid for again.
_cache: "OrderedDict[tuple[str, str, str], bytes]" = OrderedDict()
CACHE_SIZE = 300


def cached(text: str) -> bytes | None:
    s = get_settings()
    key = (s.elevenlabs_voice_id, s.elevenlabs_tts_model, text)
    audio = _cache.get(key)
    if audio is not None:
        _cache.move_to_end(key)
    return audio


async def speak(text: str) -> bytes:
    """MP3 of [text] in the shop's ElevenLabs voice."""
    settings = get_settings()
    if not settings.elevenlabs_api_key:
        raise SpeechUnavailable("no key")
    try:
        async with http.client(timeout=TIMEOUT) as client:
            r = await client.post(
                f"{BASE}/text-to-speech/{settings.elevenlabs_voice_id}",
                params={"output_format": "mp3_44100_64"},
                headers={"xi-api-key": settings.elevenlabs_api_key},
                json={"text": text, "model_id": settings.elevenlabs_tts_model},
            )
    except httpx.HTTPError as e:
        raise SpeechUnavailable(type(e).__name__) from e
    if r.status_code != 200 or not r.headers.get("content-type", "").startswith("audio/"):
        log.warning("ElevenLabs text to speech answered %s", r.status_code)
        raise SpeechUnavailable(f"status {r.status_code}")
    key = (settings.elevenlabs_voice_id, settings.elevenlabs_tts_model, text)
    _cache[key] = r.content
    while len(_cache) > CACHE_SIZE:
        _cache.popitem(last=False)
    return r.content


def reset() -> None:
    _cache.clear()
