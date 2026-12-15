"""Request dependencies: the signed-in user and their business."""

from dataclasses import dataclass
from typing import Annotated

from fastapi import Depends, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from .db import get_session
from .errors import AppError
from .models import Business, Membership, User
from .services.auth import read_access_token

Session = Annotated[AsyncSession, Depends(get_session)]


async def current_user(request: Request, session: Session) -> User:
    header = request.headers.get("authorization", "")
    scheme, _, token = header.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise AppError(401, "unauthorized", "Please sign in.")
    user = await session.get(User, read_access_token(token.strip()))
    if user is None:
        raise AppError(401, "unauthorized", "Please sign in again.")
    return user


CurrentUser = Annotated[User, Depends(current_user)]


@dataclass
class Biz:
    user: User
    business: Business
    role: str

    @property
    def id(self):
        return self.business.id

    @property
    def tz(self) -> str:
        return self.business.timezone


async def current_biz(user: CurrentUser, session: Session) -> Biz:
    row = (
        await session.execute(
            select(Business, Membership.role)
            .join(Membership, Membership.business_id == Business.id)
            .where(Membership.user_id == user.id)
            .order_by(Membership.created_at)
            .limit(1)
        )
    ).first()
    if row is None:
        raise AppError(404, "business_required", "Create your business first.")
    return Biz(user=user, business=row[0], role=row[1])


CurrentBiz = Annotated[Biz, Depends(current_biz)]


async def google_biz(biz: CurrentBiz) -> Biz:
    """Invoices, bills and payments need a Google account, not a guest."""
    if biz.user.is_guest:
        raise AppError(
            403, "google_required",
            "Sign in with Google to use invoices, bills and payments. Your guest records are kept.",
        )
    return biz


GoogleBiz = Annotated[Biz, Depends(google_biz)]
