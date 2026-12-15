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

    # "esewa": eSewa's ePay v2 (test environment by default).
    # "simulator": a local stand-in page, for working without eSewa.
    payment_provider: Literal["esewa", "simulator"] = "esewa"
    esewa_product_code: str = "EPAYTEST"
    esewa_secret_key: str = ""
    esewa_form_url: str = "https://rc-epay.esewa.com.np/api/epay/main/v2/form"
    esewa_status_url: str = "https://rc.esewa.com.np/api/epay/transaction/status/"
    # How long an unfinished attempt is kept open before it expires.
    payment_expiry_minutes: int = 60

    firebase_credentials_file: str | None = None

    demo_mode: bool = False
    jobs_enabled: bool = True
    log_level: str = "info"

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


@lru_cache
def get_settings() -> Settings:
    return Settings()
