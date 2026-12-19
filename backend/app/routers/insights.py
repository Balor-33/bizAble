"""Business advice for Insights and the Assistant: an AI model (through OpenRouter) reads the
shop's totals, or the server's own rules when none can. See services/insights.py."""

from typing import Literal

from fastapi import APIRouter, Request
from pydantic import Field

from ..deps import CurrentBiz, Session
from ..schemas.common import CamelModel, OutModel
from ..services import insights, ratelimit

router = APIRouter(tags=["insights"])


class InsightsIn(CamelModel):
    language: Literal["en", "ne"] = "en"
    # The owner's own question ("how can I sell more shawls?"), answered first.
    question: str | None = Field(None, max_length=300)
    # Ask again now, not the advice kept from earlier today.
    refresh: bool = False


class Insight(OutModel):
    kind: str          # growth, stock, pricing, cost, cash, customers
    priority: int      # 1 most important
    title: str
    detail: str
    action: str
    impact: str


class Fact(OutModel):
    key: str
    label: str
    value: str
    note: str


class InsightReport(OutModel):
    source: Literal["ai", "rules"]
    # Why the rules answered: off (no key), limit (a daily limit), unavailable (no model
    # answered). None with "ai", or when there is nothing to read yet.
    note: str | None
    # The model that wrote it ("nemotron-3-ultra-550b-a55b"), with "ai".
    model: str | None = None
    generated_at: str
    language: str
    summary: str
    health: Literal["good", "watch", "act"]
    insights: list[Insight]
    facts: list[Fact]


@router.post("/insights", response_model=InsightReport)
async def business_insights(body: InsightsIn, biz: CurrentBiz, session: Session, request: Request) -> InsightReport:
    ratelimit.limit(request, "insights", 6)
    return InsightReport(**await insights.report(session, biz.business, body.language, body.question, body.refresh))
