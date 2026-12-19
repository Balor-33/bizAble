"""Tests run against real PostgreSQL. Point TEST_DATABASE_URL at an empty database
(a Neon `test` branch, or `docker compose up db`); every table is emptied between tests."""

import os

os.environ.update({
    "DATABASE_URL": os.environ.get("TEST_DATABASE_URL",
                                   "postgresql+asyncpg://bizable@localhost:5432/bizable_test"),
    "DATABASE_URL_DIRECT": "",
    "JWT_SECRET": "test-secret-that-is-long-enough-for-hs256",
    "PUBLIC_BASE_URL": "http://test",
    "DEMO_MODE": "true",
    "JOBS_ENABLED": "false",
    "ALLOW_DEV_LOGIN": "true",
    "ESEWA_MODE": "standin",
    "ESEWA_SECRET_KEY": "",
    "ESEWA_INTENT_KEY": "",
    "GOOGLE_CLIENT_IDS": "test-client",
    "FIREBASE_CREDENTIALS_FILE": "",
    "LOG_LEVEL": "warning",
    # Never call the real ElevenLabs from tests (backend/.env may hold a key).
    "ELEVENLABS_API_KEY": "",
    # Nor a real AI provider.
    "AI_API_KEY": "",
})
os.environ.pop("DATABASE_URL_DIRECT")

import pytest  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from httpx import ASGITransport, AsyncClient  # noqa: E402
from sqlalchemy import text  # noqa: E402

from app.db import get_engine  # noqa: E402
from app.main import app  # noqa: E402
from app.seed import TABLES, seed  # noqa: E402
from app.routers import speech  # noqa: E402
from app.services import auth, elevenlabs, esewa, http, insights, ratelimit  # noqa: E402

from .fakes import FakeEsewa, fake_google  # noqa: E402


@pytest.fixture(scope="session", autouse=True)
async def database():
    engine = get_engine()
    async with engine.begin() as conn:
        await conn.execute(text("DROP SCHEMA public CASCADE"))
        await conn.execute(text("CREATE SCHEMA public"))
    cfg = Config(os.path.join(os.path.dirname(__file__), "..", "alembic.ini"))
    cfg.set_main_option("script_location", os.path.join(os.path.dirname(__file__), "..", "alembic"))
    cfg.attributes["url"] = os.environ["DATABASE_URL"]
    await __import__("asyncio").to_thread(command.upgrade, cfg, "head")
    yield


@pytest.fixture(autouse=True)
async def clean(database):
    async with get_engine().begin() as conn:
        await conn.execute(text(f"TRUNCATE {TABLES} RESTART IDENTITY CASCADE"))
    ratelimit.reset()
    speech.reset()
    elevenlabs.reset()
    insights.reset()
    auth.google_verifier = fake_google
    yield


@pytest.fixture
def fake_esewa():
    fake = FakeEsewa()
    esewa.status_checker = fake.check
    yield fake
    esewa.status_checker = None


@pytest.fixture
def standin():
    """Outgoing calls to http://test (the stand-in eSewa, and its callbacks to us) reach the app
    in-process, so a payment makes the same round trip it makes against eSewa."""
    http.transport = ASGITransport(app=app)
    yield
    http.transport = None


@pytest.fixture
async def client():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c


@pytest.fixture
async def dealers():
    await seed()


async def sign_in(client, sub="sarita", email="sarita@example.com", name="Sarita Adhikari"):
    r = await client.post("/v1/auth/google", json={"idToken": f"google:{sub}:{email}:{name}"})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['accessToken']}"}


@pytest.fixture
async def owner(client):
    """A Google user with an empty business."""
    headers = await sign_in(client)
    r = await client.post("/v1/business", json={"name": "Sarita Handicrafts", "ownerName": "Sarita Adhikari",
                                                "location": "Pokhara, Nepal"}, headers=headers)
    assert r.status_code == 201, r.text
    return headers
