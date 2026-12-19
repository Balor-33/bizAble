"""Settings, read from the environment or a local .env file."""

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    # backend/.env, wherever the process starts from. Real environment variables win.
    model_config = SettingsConfigDict(env_file=Path(__file__).resolve().parent.parent / ".env",
                                      env_file_encoding="utf-8", extra="ignore")

    # Neon: the pooled URL for the running service, the direct URL for Alembic.
    database_url: str = "postgresql+asyncpg://bizable@localhost:5432/bizable"
    database_url_direct: str | None = None
    # Neon's pooler (PgBouncer, transaction mode) cannot keep prepared statements.
    db_disable_statement_cache: bool = True

    jwt_secret: str = "change-me"
    access_token_minutes: int = 60
    refresh_token_days: int = 30

    google_client_ids: str = ""
    # Local only: POST /v1/auth/dev signs in by email without Google. Never on Render.
    allow_dev_login: bool = False

    public_base_url: str = "http://localhost:8000"

    # Where eSewa calls go:
    #   standin  this server's own stand-in for eSewa (/esewa-standin). It follows eSewa's
    #            published rules and test keys, so no eSewa account or network access is needed.
    #   test     eSewa's test (UAT) servers.
    #   live     eSewa's live servers: real money, needs your own merchant codes and keys.
    # Switching is a settings change only; the code path is the same.
    esewa_mode: Literal["standin", "test", "live"] = "standin"
    # ePay (web checkout). Key empty: eSewa's published test key (standin/test only).
    esewa_product_code: str = "EPAYTEST"
    esewa_secret_key: str = ""
    # Intent (opens the eSewa app on a phone). Key empty: eSewa's published test key.
    esewa_intent_product_code: str = "INTENT"
    esewa_intent_key: str = ""
    # Optional overrides of the addresses that esewa_mode picks.
    esewa_form_url: str = ""
    esewa_status_url: str = ""
    esewa_intent_url: str = ""
    # How long an unfinished attempt is kept open before it expires.
    payment_expiry_minutes: int = 60

    firebase_credentials_file: str | None = None

    # ElevenLabs: the main speech to text and voice for the app, called only from this server.
    # Without a key the app uses its own on-phone models. The key needs the speech_to_text and
    # text_to_speech permissions.
    elevenlabs_api_key: str = ""
    elevenlabs_stt_model: str = "scribe_v3"
    elevenlabs_tts_model: str = "eleven_v3"
    # A voice from your ElevenLabs Voice Library that speaks Nepali well.
    elevenlabs_voice_id: str = "21m00Tcm4TlvDq8ikWAM"
    # What one shop may use a day (to keep the bill down); past it the app uses the phone.
    speech_daily_seconds: int = 900
    speech_daily_characters: int = 20000

    # AI business advice (Insights and the Assistant), called only from this server. Any
    # OpenAI-style chat API: NVIDIA's (build.nvidia.com) by default; for OpenRouter set
    # AI_BASE_URL=https://openrouter.ai/api/v1 and its model names. The models are tried in
    # order. Without a key, or when none answers, the server's own rules give the advice. Only
    # totals are sent (no customer names or phone numbers).
    ai_api_key: str = ""
    ai_base_url: str = "https://integrate.api.nvidia.com/v1"
    ai_models: str = "qwen/qwen4-35b-a3b"
    # Ask the model to answer straight away, without thinking first (Qwen's chat_template_kwargs).
    ai_no_thinking: bool = True
    # What one shop may ask a day, and all shops together, to keep within the provider's free
    # limits; past either the rules answer.
    insights_daily_requests: int = 20
    insights_daily_total: int = 300

    demo_mode: bool = False
    jobs_enabled: bool = True
    log_level: str = "info"
    # Error reporting: errors go to Sentry when this is set (free plan is enough). No names,
    # phones or amounts are sent: only the stack trace, the route and the request id.
    sentry_dsn: str = ""
    sentry_environment: str = "production"

    @field_validator("database_url", "database_url_direct")
    @classmethod
    def _asyncpg_url(cls, value: str | None) -> str | None:
        """Accept Neon's copy-paste URLs: postgres://…?sslmode=require."""
        if value is None:
            return None
        if value.startswith("postgres://"):
            value = "postgresql://" + value[len("postgres://"):]
        if value.startswith("postgresql://"):
            value = "postgresql+asyncpg://" + value[len("postgresql://"):]
        value = value.replace("sslmode=require", "ssl=require")
        # asyncpg does not understand channel_binding.
        for junk in ("&channel_binding=require", "channel_binding=require&", "?channel_binding=require"):
            value = value.replace(junk, "")
        return value

    @property
    def google_audiences(self) -> list[str]:
        return [c.strip() for c in self.google_client_ids.split(",") if c.strip()]

    @property
    def base_url(self) -> str:
        return self.public_base_url.rstrip("/")

    @property
    def esewa_standin_url(self) -> str:
        return f"{self.base_url}/esewa-standin"

    @property
    def epay_form_url(self) -> str:
        return self.esewa_form_url or {
            "standin": f"{self.esewa_standin_url}/api/epay/main/v2/form",
            "test": "https://rc-epay.esewa.com.np/api/epay/main/v2/form",
            "live": "https://epay.esewa.com.np/api/epay/main/v2/form",
        }[self.esewa_mode]

    @property
    def epay_status_url(self) -> str:
        return self.esewa_status_url or {
            "standin": f"{self.esewa_standin_url}/api/epay/transaction/status/",
            "test": "https://rc.esewa.com.np/api/epay/transaction/status/",
            "live": "https://esewa.com.np/api/epay/transaction/status/",
        }[self.esewa_mode]

    @property
    def intent_api_url(self) -> str:
        """Base for book, status and cancel. eSewa has not published the live address."""
        return (self.esewa_intent_url or {
            "standin": f"{self.esewa_standin_url}/api/client/intent/payment",
            "test": "https://rc-checkout.esewa.com.np/api/client/intent/payment",
            "live": "",
        }[self.esewa_mode]).rstrip("/")


@lru_cache
def get_settings() -> Settings:
    return Settings()
