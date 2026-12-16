"""Numbers for Home, the Transactions summary and the Insights chart. All sums in SQL."""

import calendar
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from fastapi import APIRouter
from sqlalchemy import case, func, select

from ..deps import CurrentBiz, Session
from ..errors import AppError
from ..models import Invoice, Transaction
from ..schemas.common import OutModel

router = APIRouter(tags=["reports"])


class Totals(OutModel):
    sales_paisa: int
    expenses_paisa: int
    sale_count: int = 0


class MonthToDate(OutModel):
    sales_paisa: int
    expenses_paisa: int
    change_vs_last_month_pct: float | None


class ToCollect(OutModel):
    amount_paisa: int
    invoice_count: int


class ToPay(OutModel):
    amount_paisa: int
    bill_count: int


class MonthProfit(OutModel):
    month: str
    profit_paisa: int
    estimated: bool


class Dashboard(OutModel):
    today: Totals
    month_to_date: MonthToDate
    estimated_month_profit_paisa: int
    profit_change_pct: float | None
    to_collect: ToCollect
    to_pay: ToPay
    profit_by_month: list[MonthProfit]


class Day(OutModel):
    date: str
    sales_paisa: int
    expenses_paisa: int


class Weekly(OutModel):
    days: list[Day]
    week_net_paisa: int
    change_pct: float | None


class Month(OutModel):
    month: str
    revenue_paisa: int
    expenses_paisa: int
    estimated: bool


class Monthly(OutModel):
    months: list[Month]


def _bounds(tz: ZoneInfo, start: date, end_exclusive: date) -> tuple[datetime, datetime]:
    return (datetime.combine(start, datetime.min.time(), tz), datetime.combine(end_exclusive, datetime.min.time(), tz))


async def _totals(session, biz_id, start: datetime, end: datetime) -> Totals:
    row = (await session.execute(
        select(
            func.coalesce(func.sum(case((Transaction.type == "sale", Transaction.amount_paisa), else_=0)), 0),
            func.coalesce(func.sum(case((Transaction.type == "expense", Transaction.amount_paisa), else_=0)), 0),
            func.count().filter(Transaction.type == "sale", Transaction.amount_paisa > 0),
        ).where(Transaction.business_id == biz_id, Transaction.deleted_at.is_(None),
                Transaction.occurred_at >= start, Transaction.occurred_at < end)
    )).one()
    return Totals(sales_paisa=int(row[0]), expenses_paisa=int(row[1]), sale_count=int(row[2]))


def _change(before: int, after: int) -> float | None:
    return None if before == 0 else round((after - before) * 100 / abs(before), 1)


def _add_months(d: date, n: int) -> date:
    month = d.month - 1 + n
    return date(d.year + month // 12, month % 12 + 1, 1)


async def _by_month(session, biz_id, tz_name: str, first: date, end: datetime) -> dict[str, tuple[int, int]]:
    local = func.timezone(tz_name, Transaction.occurred_at)
    month = func.to_char(local, "YYYY-MM")
    rows = (await session.execute(
        select(
            month,
            func.coalesce(func.sum(case((Transaction.type == "sale", Transaction.amount_paisa), else_=0)), 0),
            func.coalesce(func.sum(case((Transaction.type == "expense", Transaction.amount_paisa), else_=0)), 0),
        ).where(Transaction.business_id == biz_id, Transaction.deleted_at.is_(None),
                Transaction.occurred_at >= datetime.combine(first, datetime.min.time(), ZoneInfo(tz_name)),
                Transaction.occurred_at < end)
        .group_by(month)
    )).all()
    return {m: (int(s), int(e)) for m, s, e in rows}


@router.get("/reports/dashboard", response_model=Dashboard)
async def dashboard(biz: CurrentBiz, session: Session) -> Dashboard:
    tz = ZoneInfo(biz.tz)
    today = datetime.now(tz).date()
    tomorrow = today + timedelta(days=1)
    month_start = today.replace(day=1)
    days_in_month = calendar.monthrange(today.year, today.month)[1]

    today_totals = await _totals(session, biz.id, *_bounds(tz, today, tomorrow))
    mtd = await _totals(session, biz.id, *_bounds(tz, month_start, tomorrow))
    last_start = _add_months(month_start, -1)
    last_days = calendar.monthrange(last_start.year, last_start.month)[1]
    last_end = last_start.replace(day=min(today.day, last_days)) + timedelta(days=1)
    last_mtd = await _totals(session, biz.id, *_bounds(tz, last_start, last_end))

    factor = days_in_month / today.day
    mtd_profit = mtd.sales_paisa - mtd.expenses_paisa
    estimated_profit = round(mtd_profit * factor)

    first = _add_months(month_start, -5)
    months = await _by_month(session, biz.id, biz.tz, first, _bounds(tz, today, tomorrow)[1])
    profit_by_month = []
    for i in range(6):
        m = _add_months(first, i)
        key = m.strftime("%Y-%m")
        sales, expenses = months.get(key, (0, 0))
        current = i == 5
        profit_by_month.append(MonthProfit(month=key, profit_paisa=estimated_profit if current else sales - expenses,
                                           estimated=current))

    collect = (await session.execute(
        select(func.coalesce(func.sum(Invoice.total_paisa - Invoice.returned_paisa), 0), func.count())
        .where(Invoice.business_id == biz.id, Invoice.direction == "sale", Invoice.status == "unpaid")
    )).one()
    pay = (await session.execute(
        select(func.coalesce(func.sum(Invoice.total_paisa - Invoice.returned_paisa), 0), func.count())
        .where(Invoice.business_id == biz.id, Invoice.direction == "purchase", Invoice.status == "accepted")
    )).one()

    return Dashboard(
        today=today_totals,
        month_to_date=MonthToDate(sales_paisa=mtd.sales_paisa, expenses_paisa=mtd.expenses_paisa,
                                  change_vs_last_month_pct=_change(last_mtd.sales_paisa, mtd.sales_paisa)),
        estimated_month_profit_paisa=estimated_profit,
        profit_change_pct=_change(last_mtd.sales_paisa - last_mtd.expenses_paisa, mtd_profit),
        to_collect=ToCollect(amount_paisa=int(collect[0]), invoice_count=int(collect[1])),
        to_pay=ToPay(amount_paisa=int(pay[0]), bill_count=int(pay[1])),
        profit_by_month=profit_by_month,
    )


@router.get("/reports/weekly", response_model=Weekly)
async def weekly(biz: CurrentBiz, session: Session, end: date | None = None) -> Weekly:
    tz = ZoneInfo(biz.tz)
    end = end or datetime.now(tz).date()
    start = end - timedelta(days=6)
    local_day = func.to_char(func.timezone(biz.tz, Transaction.occurred_at), "YYYY-MM-DD")
    rows = (await session.execute(
        select(
            local_day,
            func.coalesce(func.sum(case((Transaction.type == "sale", Transaction.amount_paisa), else_=0)), 0),
            func.coalesce(func.sum(case((Transaction.type == "expense", Transaction.amount_paisa), else_=0)), 0),
        ).where(Transaction.business_id == biz.id, Transaction.deleted_at.is_(None),
                Transaction.occurred_at >= _bounds(tz, start, end)[0],
                Transaction.occurred_at < _bounds(tz, start, end + timedelta(days=1))[1])
        .group_by(local_day)
    )).all()
    by_day = {d: (int(s), int(e)) for d, s, e in rows}
    days = []
    for i in range(7):
        d = (start + timedelta(days=i)).isoformat()
        s, e = by_day.get(d, (0, 0))
        days.append(Day(date=d, sales_paisa=s, expenses_paisa=e))
    net = sum(d.sales_paisa - d.expenses_paisa for d in days)
    prev = await _totals(session, biz.id, *_bounds(tz, start - timedelta(days=7), start))
    return Weekly(days=days, week_net_paisa=net, change_pct=_change(prev.sales_paisa - prev.expenses_paisa, net))


@router.get("/reports/monthly", response_model=Monthly)
async def monthly(biz: CurrentBiz, session: Session, months: int = 6) -> Monthly:
    if not 1 <= months <= 24:
        raise AppError(422, "validation_failed", "months must be from 1 to 24.")
    tz = ZoneInfo(biz.tz)
    today = datetime.now(tz).date()
    month_start = today.replace(day=1)
    first = _add_months(month_start, -(months - 1))
    data = await _by_month(session, biz.id, biz.tz, first, _bounds(tz, today, today + timedelta(days=1))[1])
    factor = calendar.monthrange(today.year, today.month)[1] / today.day
    out = []
    for i in range(months):
        key = _add_months(first, i).strftime("%Y-%m")
        sales, expenses = data.get(key, (0, 0))
        current = i == months - 1
        if current:
            sales, expenses = round(sales * factor), round(expenses * factor)
        out.append(Month(month=key, revenue_paisa=sales, expenses_paisa=expenses, estimated=current))
    return Monthly(months=out)
