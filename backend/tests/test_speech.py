"""Online speech: ElevenLabs is reached only from the server, every failure is a clear 503 the
app falls back on, and a shop's daily use is capped."""

import io
import wave

import httpx
import pytest

from app.config import get_settings
from app.services import elevenlabs, http


def wav(seconds: float) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(b"\0\0" * int(16000 * seconds))
    return buf.getvalue()


@pytest.fixture
def online(monkeypatch):
    """A key is set and ElevenLabs answers, without calling it."""
    monkeypatch.setattr(get_settings(), "elevenlabs_api_key", "test-key")
    calls = {"transcribe": [], "speak": []}

    async def transcribe(audio, filename, content_type, language, keyterms=None):
        calls["transcribe"].append(language)
        calls.setdefault("keyterms", []).append(keyterms)
        return "दुई वटा बटुवा बेचें"

    async def speak(text):
        calls["speak"].append(text)
        elevenlabs._cache[(get_settings().elevenlabs_voice_id, get_settings().elevenlabs_tts_model, text)] = b"ID3mp3"
        return b"ID3mp3"

    monkeypatch.setattr(elevenlabs, "transcribe", transcribe)
    monkeypatch.setattr(elevenlabs, "speak", speak)
    return calls


async def test_without_a_key_the_app_is_told_to_use_the_phone(client, owner):
    assert (await client.get("/v1/speech/status", headers=owner)).json() == {"online": False}
    r = await client.post("/v1/speech/transcribe", headers=owner, files={"audio": ("a.wav", wav(1), "audio/wav")})
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "speech_unavailable"


async def test_speech_needs_sign_in(client):
    r = await client.post("/v1/speech/transcribe", files={"audio": ("a.wav", wav(1), "audio/wav")})
    assert r.status_code == 401


async def test_transcribe_and_speak(client, owner, online):
    r = await client.post("/v1/speech/transcribe", headers=owner, data={"language": "ne"},
                          files={"audio": ("a.wav", wav(2), "audio/wav")})
    assert r.status_code == 200, r.text
    assert r.json() == {"text": "दुई वटा बटुवा बेचें", "engine": "elevenlabs"}
    assert online["transcribe"] == ["ne"]

    for _ in range(2):
        r = await client.post("/v1/speech/speak", headers=owner, json={"text": "ग्राहकको मोबाइल नम्बर के हो?"})
        assert r.status_code == 200
        assert r.headers["content-type"] == "audio/mpeg"
    # The same question twice is made once.
    assert len(online["speak"]) == 1


async def test_either_language_and_the_shops_words(client, owner, online):
    # An owner may speak Nepali with the app in English: ElevenLabs is left to tell which.
    r = await client.post(
        "/v1/speech/transcribe",
        headers=owner,
        data={"language": "en", "detect": "auto", "keyterms": ["Dhaka tote bag", "Woven coin purse"]},
        files={"audio": ("a.wav", wav(1), "audio/wav")},
    )
    assert r.status_code == 200, r.text
    assert online["transcribe"] == [None]
    assert online["keyterms"] == [["Dhaka tote bag", "Woven coin purse"]]


async def test_key_terms_are_only_a_hint(monkeypatch):
    """Sent as ElevenLabs allows them; if it refuses them, it is heard without them."""
    monkeypatch.setattr(get_settings(), "elevenlabs_api_key", "test-key")
    sent = []

    def answer(request: httpx.Request) -> httpx.Response:
        body = request.content.decode("utf-8", "ignore")
        sent.append(body.count('name="keyterms"'))
        if 'name="keyterms"' in body:
            return httpx.Response(400, json={"detail": "bad"})
        assert 'name="language_code"' not in body
        return httpx.Response(200, json={"text": " two bags sold ", "language_code": "eng"})

    monkeypatch.setattr(http, "transport", httpx.MockTransport(answer))
    words = ["Dhaka tote bag", "dhaka TOTE bag", "a [b] {c}", "x", "one two three four five six"]
    text = await elevenlabs.transcribe(b"RIFF", "a.wav", "audio/wav", None, words)
    assert text == "two bags sold"
    # Repeats, one-letter words dropped; brackets out; at most five words each.
    assert sent == [3, 0]
    assert elevenlabs._keyterms(words) == ["Dhaka tote bag", "a b c", "one two three four five"]


async def test_a_failure_is_unavailable_not_an_error(client, owner, online, monkeypatch):
    async def broken(*args):
        raise elevenlabs.SpeechUnavailable("status 401")

    monkeypatch.setattr(elevenlabs, "speak", broken)
    r = await client.post("/v1/speech/speak", headers=owner, json={"text": "Hello"})
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "speech_unavailable"


async def test_nothing_is_sent_when_online_voice_is_off(client, owner, online):
    prefs = (await client.get("/v1/me/preferences", headers=owner)).json()
    assert prefs["onlineVoice"] is True
    r = await client.put("/v1/me/preferences", headers=owner, json={**prefs, "onlineVoice": False})
    assert r.status_code == 200 and r.json()["onlineVoice"] is False
    r = await client.post("/v1/speech/transcribe", headers=owner, files={"audio": ("a.wav", wav(1), "audio/wav")})
    assert r.status_code == 409
    assert r.json()["error"]["code"] == "speech_off"
    assert (await client.post("/v1/speech/speak", headers=owner, json={"text": "Hi"})).status_code == 409
    assert online["transcribe"] == [] and online["speak"] == []


async def test_daily_limit(client, owner, online, monkeypatch):
    monkeypatch.setattr(get_settings(), "speech_daily_seconds", 5)
    ok = await client.post("/v1/speech/transcribe", headers=owner, files={"audio": ("a.wav", wav(4), "audio/wav")})
    assert ok.status_code == 200
    over = await client.post("/v1/speech/transcribe", headers=owner, files={"audio": ("a.wav", wav(4), "audio/wav")})
    assert over.status_code == 429
    assert over.json()["error"]["code"] == "speech_limit"
