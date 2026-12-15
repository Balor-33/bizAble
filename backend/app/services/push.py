"""Firebase Cloud Messaging. Without FIREBASE_CREDENTIALS_FILE, pushes are marked 'skipped'."""

import asyncio
import logging
from collections.abc import Iterable
from pathlib import Path
from uuid import UUID

from sqlalchemy import select

from ..config import get_settings
from ..db import sessionmaker
from ..models import Device, Membership, Notification

log = logging.getLogger("bizable.push")
MAX_ATTEMPTS = 5
_app = None
_unavailable = False


def _firebase():
    global _app, _unavailable
    if _app is not None or _unavailable:
        return _app
    path = get_settings().firebase_credentials_file
    if not path or not Path(path).exists():
        _unavailable = True
        return None
    import firebase_admin
    from firebase_admin import credentials

    _app = firebase_admin.initialize_app(credentials.Certificate(path))
    return _app


def _send_sync(tokens: list[str], data: dict[str, str]) -> tuple[int, list[str]]:
    """Returns (sent count, tokens Firebase says are gone)."""
    from firebase_admin import messaging

    message = messaging.MulticastMessage(
        tokens=tokens, data=data, android=messaging.AndroidConfig(priority="high"),
    )
    result = messaging.send_each_for_multicast(message, app=_firebase())
    dead: list[str] = []
    for token, response in zip(tokens, result.responses):
        if not response.success and isinstance(
            response.exception, (messaging.UnregisteredError, messaging.SenderIdMismatchError)
        ):
            dead.append(token)
    return result.success_count, dead


async def dispatch(notification_ids: Iterable[UUID]) -> None:
    """Send queued notifications. Safe to call again; only 'queued' rows are sent."""
    ids = list(notification_ids)
    if not ids:
        return
    async with sessionmaker()() as session:
        notes = (await session.execute(
            select(Notification).where(Notification.id.in_(ids), Notification.push_status == "queued")
            .with_for_update(skip_locked=True)
        )).scalars().all()
        for note in notes:
            await _send_one(session, note)
        await session.commit()


async def _send_one(session, note: Notification) -> None:
    if _firebase() is None:
        note.push_status = "skipped"
        return
    tokens = (await session.execute(
        select(Device.fcm_token).join(Membership, Membership.user_id == Device.user_id)
        .where(Membership.business_id == note.business_id)
    )).scalars().all()
    if not tokens:
        note.push_status = "skipped"
        return
    data = {
        "type": note.type,
        "id": str(note.invoice_id or note.product_id or note.id),
        "notificationId": str(note.id),
        "title": note.title,
        "body": note.body,
    }
    note.push_attempts += 1
    try:
        sent, dead = await asyncio.to_thread(_send_sync, list(tokens), data)
    except Exception:  # network or Firebase error: retried by the background loop
        log.warning("push failed for notification %s", note.id, exc_info=True)
        sent, dead = 0, []
    if dead:
        for device in (await session.execute(select(Device).where(Device.fcm_token.in_(dead)))).scalars():
            await session.delete(device)
    if sent:
        note.push_status = "sent"
    elif note.push_attempts >= MAX_ATTEMPTS:
        note.push_status = "failed"


async def retry_queued() -> None:
    async with sessionmaker()() as session:
        ids = (await session.execute(
            select(Notification.id).where(Notification.push_status == "queued")
            .order_by(Notification.created_at).limit(100)
        )).scalars().all()
    await dispatch(ids)
