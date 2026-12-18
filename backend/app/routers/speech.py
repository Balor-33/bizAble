"""Speech for the app: the owner's words to text, and the app's questions to speech, through
ElevenLabs. The phone sends a recording only while online voice is on (it says so during
setup); the words are worked out on the phone, and nothing here is stored. Every failure is
503 speech_unavailable or 429 speech_limit, and the app then uses its on-phone models."""

import io
import wave
from collections import defaultdict
from datetime import date
from typing import Literal

from fastapi import APIRouter, File, Form, Request, Response, UploadFile
from pydantic import Field
from sqlalchemy import select

from ..config import get_settings
from ..deps import CurrentBiz, Session
from ..errors import AppError
from ..models import Preferences
from ..schemas.common import CamelModel, OutModel
from ..services import elevenlabs, ratelimit

router = APIRouter(tags=["speech"])

MAX_AUDIO_BYTES = 2_500_000  # about a minute of 16 kHz mono WAV; the app stops at 30 s

# Use per shop per day. One instance, so memory is enough; a restart forgives the day.
_used: dict[tuple[str, date], list[float]] = defaultdict(lambda: [0.0, 0.0])


def _unavailable() -> AppError:
    return AppError(503, "speech_unavailable", "Online voice is not available right now.")


def _seconds(audio: bytes) -> float:
    try:
        with wave.open(io.BytesIO(audio)) as w:
            return w.getnframes() / float(w.getframerate() or 16000)
    except (wave.Error, EOFError):
        return len(audio) / 32000  # 16 kHz, 16-bit mono


def _charge(biz_id, seconds: float = 0, characters: int = 0) -> None:
    s = get_settings()
    used = _used[(str(biz_id), date.today())]
    if used[0] + seconds > s.speech_daily_seconds or used[1] + characters > s.speech_daily_characters:
        raise AppError(429, "speech_limit", "Today's online voice is used up. The phone's own voice takes over.")
    used[0] += seconds
    used[1] += characters
    if len(_used) > 5000:
        _used.clear()


async def _allowed(session, biz) -> None:
    """The owner turned online voice off: nothing of theirs goes to ElevenLabs."""
    on = await session.scalar(select(Preferences.online_voice).where(Preferences.user_id == biz.user.id))
    if on is False:
        raise AppError(409, "speech_off", "Online voice is off in Settings, so speech stays on the phone.")


class SpeechStatus(OutModel):
    online: bool


@router.get("/speech/status")
async def status(biz: CurrentBiz) -> SpeechStatus:
    return SpeechStatus(online=elevenlabs.configured())


class Transcript(OutModel):
    text: str
    engine: str


@router.post("/speech/transcribe")
async def transcribe(
    request: Request,
    biz: CurrentBiz,
    session: Session,
    audio: UploadFile = File(...),
    language: Literal["ne", "en"] = Form("ne"),
    # "auto": the owner may speak Nepali with the app in English, or English in Nepali.
    detect: Literal["auto", "app"] = Form("app"),
    keyterms: list[str] = Form(default_factory=list),
) -> Transcript:
    ratelimit.limit(request, "speech", 40)
    if not elevenlabs.configured():
        raise _unavailable()
    await _allowed(session, biz)
    data = await audio.read(MAX_AUDIO_BYTES + 1)
    if not data or len(data) > MAX_AUDIO_BYTES:
        raise AppError(413, "audio_too_long", "That recording is too long. Say it in under 30 seconds.")
    _charge(biz.id, seconds=_seconds(data))
    try:
        text = await elevenlabs.transcribe(
            data,
            audio.filename or "speech.wav",
            audio.content_type or "audio/wav",
            None if detect == "auto" else language,
            # One field per word, or one field of lines (as the app sends them).
            [t for k in keyterms for t in k.splitlines() if t.strip()][: elevenlabs.MAX_KEYTERMS],
        )
    except elevenlabs.SpeechUnavailable:
        raise _unavailable() from None
    return Transcript(text=text, engine="elevenlabs")


class SpeakIn(CamelModel):
    text: str = Field(min_length=1, max_length=400)


@router.post("/speech/speak", response_class=Response)
async def speak(body: SpeakIn, request: Request, biz: CurrentBiz, session: Session) -> Response:
    ratelimit.limit(request, "speech", 40)
    if not elevenlabs.configured():
        raise _unavailable()
    await _allowed(session, biz)
    text = body.text.strip()
    audio = elevenlabs.cached(text)
    if audio is None:
        _charge(biz.id, characters=len(text))
        try:
            audio = await elevenlabs.speak(text)
        except elevenlabs.SpeechUnavailable:
            raise _unavailable() from None
    return Response(content=audio, media_type="audio/mpeg", headers={"Cache-Control": "private, max-age=86400"})


def reset() -> None:
    _used.clear()
