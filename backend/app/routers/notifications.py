"""The bell list and push device registration."""

from datetime import UTC, datetime
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Response
from pydantic import Field
from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert

from ..deps import CurrentBiz, CurrentUser, Session
from ..errors import not_found
from ..models import Device, Notification
from ..schemas.common import CamelModel, OutModel, iso

router = APIRouter(tags=["notifications"])


class NotificationOut(OutModel):
    id: str
    type: str
    title: str
    body: str
    invoice_id: str | None
    product_id: str | None
    read: bool
    created_at: str


class NotificationList(OutModel):
    items: list[NotificationOut]
    unread_count: int


class DeviceIn(CamelModel):
    token: str = Field(min_length=10, max_length=4096)
    platform: Literal["android", "ios"] = "android"


@router.get("/notifications", response_model=NotificationList)
async def list_notifications(biz: CurrentBiz, session: Session, limit: int = 50) -> NotificationList:
    rows = (await session.execute(
        select(Notification).where(Notification.business_id == biz.id)
        .order_by(Notification.created_at.desc()).limit(min(max(limit, 1), 200))
    )).scalars().all()
    unread = (await session.execute(
        select(func.count()).select_from(Notification)
        .where(Notification.business_id == biz.id, Notification.read_at.is_(None))
    )).scalar_one()
    return NotificationList(
        items=[NotificationOut(
            id=str(n.id), type=n.type, title=n.title, body=n.body,
            invoice_id=str(n.invoice_id) if n.invoice_id else None,
            product_id=str(n.product_id) if n.product_id else None,
            read=n.read_at is not None, created_at=iso(n.created_at, biz.tz),
        ) for n in rows],
        unread_count=unread,
    )


@router.post("/notifications/{notification_id}/read", status_code=204)
async def mark_read(notification_id: UUID, biz: CurrentBiz, session: Session) -> Response:
    result = await session.execute(
        update(Notification).where(Notification.id == notification_id, Notification.business_id == biz.id)
        .values(read_at=func.coalesce(Notification.read_at, datetime.now(UTC)))
    )
    if result.rowcount == 0:
        raise not_found("notification")
    await session.commit()
    return Response(status_code=204)


@router.post("/notifications/read-all", status_code=204)
async def mark_all_read(biz: CurrentBiz, session: Session) -> Response:
    await session.execute(
        update(Notification).where(Notification.business_id == biz.id, Notification.read_at.is_(None))
        .values(read_at=datetime.now(UTC))
    )
    await session.commit()
    return Response(status_code=204)


@router.post("/devices", status_code=204)
async def register_device(body: DeviceIn, user: CurrentUser, session: Session) -> Response:
    """A token moves to whoever registered it last (a shared phone)."""
    now = datetime.now(UTC)
    await session.execute(
        insert(Device).values(user_id=user.id, fcm_token=body.token, platform=body.platform, last_seen_at=now)
        .on_conflict_do_update(index_elements=["fcm_token"],
                               set_={"user_id": user.id, "platform": body.platform, "last_seen_at": now})
    )
    await session.commit()
    return Response(status_code=204)


@router.delete("/devices/{token}", status_code=204)
async def unregister_device(token: str, user: CurrentUser, session: Session) -> Response:
    await session.execute(delete(Device).where(Device.fcm_token == token, Device.user_id == user.id))
    await session.commit()
    return Response(status_code=204)
