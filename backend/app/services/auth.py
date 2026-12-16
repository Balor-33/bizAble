"""Google ID token check, BizAble access tokens and rotating refresh tokens."""

import asyncio
import hashlib
import secrets
from datetime import UTC, datetime, timedelta
from typing import Any, Callable
from uuid import UUID

import jwt
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import get_settings
from ..errors import AppError
from ..models import RefreshToken, User

_GOOGLE_ISSUERS = {"accounts.google.com", "https://accounts.google.com"}


def _verify_google_sync(token: str) -> dict[str, Any]:
    from google.auth.transport import requests as google_requests
    from google.oauth2 import id_token

    audiences = get_settings().google_audiences
    if not audiences:
        raise AppError(503, "google_not_configured", "Google sign-in is not set up on this server yet.")
    try:
        claims = id_token.verify_oauth2_token(token, google_requests.Request(), audience=audiences)
    except ValueError as exc:
        raise AppError(401, "invalid_google_token", "Google sign-in could not be confirmed. Please try again.") from exc
    if claims.get("iss") not in _GOOGLE_ISSUERS:
        raise AppError(401, "invalid_google_token", "Google sign-in could not be confirmed. Please try again.")
    return claims


# Tests replace this with a fake.
google_verifier: Callable[[str], dict[str, Any]] = _verify_google_sync


async def verify_google(token: str) -> dict[str, Any]:
    return await asyncio.to_thread(google_verifier, token)


def make_access_token(user_id: UUID) -> str:
    settings = get_settings()
    now = datetime.now(UTC)
    payload = {
        "sub": str(user_id),
        "typ": "access",
        "iat": now,
        "exp": now + timedelta(minutes=settings.access_token_minutes),
    }
    return jwt.encode(payload, settings.jwt_secret, algorithm="HS256")


def read_access_token(token: str) -> UUID:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
        if payload.get("typ") != "access":
            raise jwt.InvalidTokenError("wrong type")
        return UUID(payload["sub"])
    except (jwt.InvalidTokenError, KeyError, ValueError) as exc:
        raise AppError(401, "unauthorized", "Please sign in again.") from exc


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


async def issue_tokens(session: AsyncSession, user: User) -> dict[str, Any]:
    settings = get_settings()
    refresh = secrets.token_urlsafe(32)
    session.add(
        RefreshToken(
            user_id=user.id,
            token_hash=_hash(refresh),
            expires_at=datetime.now(UTC) + timedelta(days=settings.refresh_token_days),
        )
    )
    return {
        "accessToken": make_access_token(user.id),
        "refreshToken": refresh,
        "expiresIn": settings.access_token_minutes * 60,
    }


async def rotate_refresh(session: AsyncSession, token: str) -> User:
    """Use a refresh token once. Reusing an old one ends every session of that user."""
    row = (
        await session.execute(select(RefreshToken).where(RefreshToken.token_hash == _hash(token)).with_for_update())
    ).scalar_one_or_none()
    if row is None:
        raise AppError(401, "unauthorized", "Please sign in again.")
    now = datetime.now(UTC)
    if row.revoked_at is not None:
        await revoke_all(session, row.user_id)
        await session.commit()
        raise AppError(401, "unauthorized", "Please sign in again.")
    if row.expires_at <= now:
        raise AppError(401, "unauthorized", "Please sign in again.")
    row.revoked_at = now
    user = await session.get(User, row.user_id)
    if user is None:
        raise AppError(401, "unauthorized", "Please sign in again.")
    return user


async def revoke(session: AsyncSession, token: str) -> None:
    await session.execute(
        update(RefreshToken)
        .where(RefreshToken.token_hash == _hash(token), RefreshToken.revoked_at.is_(None))
        .values(revoked_at=datetime.now(UTC))
    )


async def revoke_all(session: AsyncSession, user_id: UUID) -> None:
    await session.execute(
        update(RefreshToken)
        .where(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None))
        .values(revoked_at=datetime.now(UTC))
    )
