from typing import Literal
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import Field, field_validator

from .common import CamelModel, OutModel


def _check_tz(value: str | None) -> str | None:
    if value is None:
        return None
    try:
        ZoneInfo(value)
    except (ZoneInfoNotFoundError, ValueError) as exc:
        raise ValueError("Unknown time zone") from exc
    return value


class GoogleIn(CamelModel):
    id_token: str = Field(min_length=10)


class GuestIn(CamelModel):
    device_id: str = Field(min_length=8, max_length=200)


class RefreshIn(CamelModel):
    refresh_token: str = Field(min_length=10)


class DevLoginIn(CamelModel):
    email: str = Field(min_length=3, max_length=200)
    name: str = ""


class UserOut(OutModel):
    id: str
    name: str
    email: str | None
    is_guest: bool


class AuthOut(OutModel):
    access_token: str
    refresh_token: str
    expires_in: int
    user: UserOut
    is_new_user: bool


class BusinessIn(CamelModel):
    name: str = Field(min_length=1, max_length=120)
    owner_name: str = Field(default="", max_length=120)
    location: str = Field(default="", max_length=200)
    currency: Literal["NPR"] = "NPR"
    timezone: str = "Asia/Kathmandu"
    with_sample_data: bool = False

    _tz = field_validator("timezone")(_check_tz)


class BusinessPatch(CamelModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    owner_name: str | None = Field(default=None, max_length=120)
    location: str | None = Field(default=None, max_length=200)
    currency: Literal["NPR"] | None = None
    timezone: str | None = None

    _tz = field_validator("timezone")(_check_tz)


class BusinessOut(OutModel):
    id: str
    name: str
    owner_name: str
    location: str
    currency: str
    timezone: str
    is_sample: bool


class PreferencesIO(CamelModel):
    language: Literal["en", "ne"] = "en"
    high_contrast: bool = False
    voice_assisted: bool = False
    simplified: bool = False
    reduced_motion: bool = False
    text_size: int = Field(default=100, ge=100, le=200)
    speech_rate: float = Field(default=1.0, ge=0.5, le=2.0)
    onboarding_completed: bool = False
    # Dates and months in Bikram Sambat (bs), as shops in Nepal count them, or Gregorian (ad).
    calendar: Literal["bs", "ad"] = "bs"
    # The owner's recordings may go to ElevenLabs through this server; off keeps speech on the phone.
    online_voice: bool = True
