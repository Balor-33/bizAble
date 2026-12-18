"""Business profile and preferences."""

from decimal import Decimal

from fastapi import APIRouter
from sqlalchemy import select

from ..deps import CurrentBiz, CurrentUser, Session
from ..errors import AppError
from ..models import Business, Membership, Preferences
from ..schemas.accounts import BusinessIn, BusinessOut, BusinessPatch, PreferencesIO
from ..services.audit import audit
from ..services.sample import create_sample_business

router = APIRouter(tags=["business"])


def business_out(b: Business) -> BusinessOut:
    return BusinessOut(id=str(b.id), name=b.name, owner_name=b.owner_name, location=b.location,
                       currency=b.currency, timezone=b.timezone, is_sample=b.is_sample)


@router.get("/business", response_model=BusinessOut)
async def get_business(biz: CurrentBiz) -> BusinessOut:
    return business_out(biz.business)


@router.post("/business", response_model=BusinessOut, status_code=201)
async def create_business(body: BusinessIn, user: CurrentUser, session: Session) -> BusinessOut:
    existing = (await session.execute(
        select(Membership.business_id).where(Membership.user_id == user.id)
    )).first()
    if existing is not None:
        raise AppError(409, "business_exists", "You already have a business. Edit it instead.")
    if body.with_sample_data:
        business = await create_sample_business(session, name=body.name, owner_name=body.owner_name,
                                                location=body.location)
    else:
        business = Business(name=body.name, owner_name=body.owner_name, location=body.location,
                            currency=body.currency, timezone=body.timezone)
        session.add(business)
        await session.flush()
    business.timezone = body.timezone
    session.add(Membership(user_id=user.id, business_id=business.id, role="owner"))
    audit(session, business_id=business.id, user_id=user.id, table="businesses", record_id=business.id,
          action="create", after={"name": business.name})
    await session.commit()
    return business_out(business)


@router.patch("/business", response_model=BusinessOut)
async def update_business(body: BusinessPatch, biz: CurrentBiz, session: Session) -> BusinessOut:
    b = biz.business
    before = {"name": b.name, "ownerName": b.owner_name, "location": b.location, "timezone": b.timezone}
    for field, value in body.model_dump(exclude_unset=True).items():
        if value is not None:
            setattr(b, field, value)
    audit(session, business_id=b.id, user_id=biz.user.id, table="businesses", record_id=b.id,
          action="update", before=before,
          after={"name": b.name, "ownerName": b.owner_name, "location": b.location, "timezone": b.timezone})
    await session.commit()
    return business_out(b)


async def _prefs(session, user_id) -> Preferences:
    prefs = await session.get(Preferences, user_id)
    if prefs is None:
        prefs = Preferences(user_id=user_id)
        session.add(prefs)
        await session.flush()
    return prefs


def _prefs_out(p: Preferences) -> PreferencesIO:
    return PreferencesIO(
        language=p.language, high_contrast=p.high_contrast, voice_assisted=p.voice_assisted,
        simplified=p.simplified, reduced_motion=p.reduced_motion, text_size=p.text_size,
        speech_rate=float(p.speech_rate), onboarding_completed=p.onboarding_completed, calendar=p.calendar,
        online_voice=p.online_voice,
    )


@router.get("/me/preferences", response_model=PreferencesIO)
async def get_preferences(user: CurrentUser, session: Session) -> PreferencesIO:
    prefs = await _prefs(session, user.id)
    await session.commit()
    return _prefs_out(prefs)


@router.put("/me/preferences", response_model=PreferencesIO)
async def put_preferences(body: PreferencesIO, user: CurrentUser, session: Session) -> PreferencesIO:
    prefs = await _prefs(session, user.id)
    for field, value in body.model_dump().items():
        setattr(prefs, field, Decimal(str(round(value, 2))) if field == "speech_rate" else value)
    await session.commit()
    return _prefs_out(prefs)
