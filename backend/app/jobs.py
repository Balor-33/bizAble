"""One background loop, every 60 seconds: check open payments, retry push, remind about overdue
credit (Sunday mornings), clean up.

Fine for one Render instance. With more than one, move these to a Render cron job
or guard them with a PostgreSQL advisory lock.
"""

import asyncio
import logging
from datetime import UTC, datetime, timedelta

from sqlalchemy import delete, or_

from .db import sessionmaker
from .models import IdempotencyKey, RefreshToken
from .services import credit, payments, push

log = logging.getLogger("bizable.jobs")
INTERVAL = 60


async def check_open_payments() -> None:
    async with sessionmaker()() as session:
        ids = await payments.open_payments(session)
    for payment_id in ids:
        async with sessionmaker()() as session:
            _, notes = await payments.reconcile(session, payment_id)
        await push.dispatch([n.id for n in notes])


async def clean_up() -> None:
    now = datetime.now(UTC)
    async with sessionmaker()() as session:
        await session.execute(delete(IdempotencyKey).where(IdempotencyKey.created_at < now - timedelta(hours=24)))
        await session.execute(delete(RefreshToken).where(or_(
            RefreshToken.expires_at < now,
            RefreshToken.revoked_at < now - timedelta(days=7),
        )))
        await session.commit()


async def run_once(tick: int) -> None:
    for job in (check_open_payments, push.retry_queued):
        try:
            await job()
        except Exception:
            log.exception("background job %s failed", job.__name__)
    if tick % 15 == 0:
        try:
            await credit.remind_overdue()
        except Exception:
            log.exception("overdue reminders failed")
    if tick % (24 * 60) == 0:
        try:
            await clean_up()
        except Exception:
            log.exception("clean-up failed")


async def loop() -> None:
    tick = 0
    while True:
        await asyncio.sleep(INTERVAL)
        tick += 1
        await run_once(tick)
