"""ElevenLabs speech to text (Scribe) and text to speech, called only from this server, so the
API key never reaches a phone. Any failure is SpeechUnavailable: the app then uses its own
on-phone models, so a slow or missing ElevenLabs never stops the owner."""

import logging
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


async def transcribe(audio: bytes, filename: str, content_type: str, language: str) -> str:
    settings = get_settings()
    if not settings.elevenlabs_api_key:
        raise SpeechUnavailable("no key")
    data = {"model_id": settings.elevenlabs_stt_model, "tag_audio_events": "false"}
    if language in LANGUAGES:
        data["language_code"] = LANGUAGES[language]
    try:
        async with http.client(timeout=TIMEOUT) as client:
            r = await client.post(
                f"{BASE}/speech-to-text",
                headers={"xi-api-key": settings.elevenlabs_api_key},
                data=data,
                files={"file": (filename, audio, content_type)},
            )
    except httpx.HTTPError as e:
        raise SpeechUnavailable(type(e).__name__) from e
    if r.status_code != 200:
        log.warning("ElevenLabs speech to text answered %s", r.status_code)
        raise SpeechUnavailable(f"status {r.status_code}")
    return str(r.json().get("text") or "").strip()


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
