"""Sign-in: Google, guest, guest upgrade, refresh, logout; plus /me."""

from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import get_settings
from ..db import get_session
from ..deps import CurrentUser
from ..errors import AppError
from ..models import Business, Membership, Preferences, User
from ..schemas.accounts import AuthOut, DevLoginIn, GoogleIn, GuestIn, RefreshIn, UserOut
from ..services import auth
from ..services.ratelimit import limit

router = APIRouter(tags=["auth"])
Session = Annotated[AsyncSession, Depends(get_session)]


def user_out(user: User) -> UserOut:
    return UserOut(id=str(user.id), name=user.name, email=user.email, is_guest=user.is_guest)


async def _respond(session: AsyncSession, user: User, is_new: bool) -> AuthOut:
    tokens = await auth.issue_tokens(session, user)
    await session.commit()
    return AuthOut(
        access_token=tokens["accessToken"], refresh_token=tokens["refreshToken"],
        expires_in=tokens["expiresIn"], user=user_out(user), is_new_user=is_new,
    )


async def _find_or_create_google_user(session: AsyncSession, claims: dict) -> tuple[User, bool]:
    sub = claims["sub"]
    user = (await session.execute(select(User).where(User.google_sub == sub))).scalar_one_or_none()
    if user is not None:
        user.email = claims.get("email") or user.email
        return user, False
    user = User(google_sub=sub, email=claims.get("email"), name=claims.get("name") or "")
    session.add(user)
    await session.flush()
    session.add(Preferences(user_id=user.id))
    return user, True


@router.post("/auth/google", response_model=AuthOut)
async def sign_in_google(request: Request, body: GoogleIn, session: Session) -> AuthOut:
    limit(request, "auth", 20)
    claims = await auth.verify_google(body.id_token)
    user, is_new = await _find_or_create_google_user(session, claims)
    return await _respond(session, user, is_new)


@router.post("/auth/dev", response_model=AuthOut, include_in_schema=False)
async def sign_in_dev(request: Request, body: DevLoginIn, session: Session) -> AuthOut:
    """Local development only (ALLOW_DEV_LOGIN=true): sign in by email, no Google."""
    limit(request, "auth", 20)
    if not get_settings().allow_dev_login:
        raise AppError(404, "not_found", "That address does not exist.")
    claims = {"sub": f"dev:{body.email.lower()}", "email": body.email, "name": body.name}
    user, is_new = await _find_or_create_google_user(session, claims)
    return await _respond(session, user, is_new)


@router.post("/auth/guest", response_model=AuthOut)
async def sign_in_guest(request: Request, body: GuestIn, session: Session) -> AuthOut:
    limit(request, "auth", 20)
    user = (await session.execute(select(User).where(User.guest_device_id == body.device_id))).scalar_one_or_none()
    if user is not None and user.is_guest:
        return await _respond(session, user, False)
    if user is not None:
        raise AppError(409, "device_upgraded", "This device's guest account now signs in with Google.")
    user = User(is_guest=True, guest_device_id=body.device_id, name="Guest")
    session.add(user)
    await session.flush()
    session.add(Preferences(user_id=user.id))
    # Like a Google user, a guest sets up their own shop next (POST /business).
    return await _respond(session, user, True)


@router.post("/auth/guest/upgrade", response_model=AuthOut)
async def upgrade_guest(request: Request, body: GoogleIn, user: CurrentUser, session: Session) -> AuthOut:
    limit(request, "auth", 20)
    if not user.is_guest:
        raise AppError(409, "not_guest", "This account already signs in with Google.")
    claims = await auth.verify_google(body.id_token)
    taken = (await session.execute(select(User.id).where(User.google_sub == claims["sub"]))).scalar_one_or_none()
    if taken is not None:
        raise AppError(409, "account_exists",
                       "That Google account already has a BizAble account. Sign in with it instead.")
    user.google_sub = claims["sub"]
    user.email = claims.get("email")
    user.name = claims.get("name") or user.name
    user.is_guest = False
    return await _respond(session, user, False)


@router.post("/auth/refresh", response_model=AuthOut)
async def refresh(request: Request, body: RefreshIn, session: Session) -> AuthOut:
    limit(request, "auth-refresh", 60)
    user = await auth.rotate_refresh(session, body.refresh_token)
    return await _respond(session, user, False)


@router.post("/auth/logout", status_code=204)
async def logout(body: RefreshIn, session: Session) -> Response:
    await auth.revoke(session, body.refresh_token)
    await session.commit()
    return Response(status_code=204)


@router.get("/me", response_model=UserOut)
async def me(user: CurrentUser) -> UserOut:
    return user_out(user)


@router.delete("/me", status_code=204)
async def delete_me(user: CurrentUser, session: Session) -> Response:
    """Delete the user, and every business where they are the only member."""
    business_ids = (await session.execute(
        select(Membership.business_id).where(Membership.user_id == user.id)
    )).scalars().all()
    for business_id in business_ids:
        members = (await session.execute(
            select(func.count()).select_from(Membership).where(Membership.business_id == business_id)
        )).scalar_one()
        if members == 1:
            await session.execute(delete(Business).where(Business.id == business_id))
    await session.execute(delete(User).where(User.id == user.id))
    await session.commit()
    return Response(status_code=204)
