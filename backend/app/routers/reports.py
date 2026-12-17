"""Numbers for Home, the Sales & Purchases summary and Insights. All sums in SQL.

Two kinds of number: money in and out (sales, expenses), and profit, which is sales less what the
goods sold cost less the expenses that did not buy stock. See services/profit.py."""

from datetime import date, datetime, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Query
from sqlalchemy import Numeric, case, func, select

from ..deps import CurrentBiz, Session
from ..errors import AppError
from ..models import Invoice, InvoiceLine, Product, Transaction
from ..schemas.common import OutModel
from ..services import credit, months as cal
from ..services.months import Calendar
from ..services.money import qty_str

router = APIRouter(tags=["reports"])


class Totals(OutModel):
    sales_paisa: int
    expenses_paisa: int
    sale_count: int = 0
    cost_of_sales_paisa: int = 0      # what the goods sold cost the shop, where known
    stock_bought_paisa: int = 0       # the part of the expenses that bought stock
    profit_paisa: int = 0             # sales - cost of sales - (expenses - stock bought)
    uncosted_sales_paisa: int = 0     # sales of products with no cost price: profit is too high by their cost


class MonthToDate(OutModel):
    sales_paisa: int
    expenses_paisa: int
    change_vs_last_month_pct: float | None
    profit_paisa: int = 0
    uncosted_sales_paisa: int = 0


class ToCollect(OutModel):
    amount_paisa: int
    invoice_count: int
    overdue_paisa: int = 0          # the part past its due date
    overdue_customers: int = 0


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
    profit_paisa: int = 0


class Weekly(OutModel):
    days: list[Day]
    week_net_paisa: int
    change_pct: float | None


class Month(OutModel):
    month: str
    revenue_paisa: int
    expenses_paisa: int
    estimated: bool
    profit_paisa: int = 0


class Monthly(OutModel):
    months: list[Month]


def _bounds(tz: ZoneInfo, start: date, end_exclusive: date) -> tuple[datetime, datetime]:
    return (datetime.combine(start, datetime.min.time(), tz), datetime.combine(end_exclusive, datetime.min.time(), tz))


def _sums():
    """sales, expenses, sale count, cost of sales, stock bought, uncosted sales."""
    sale = Transaction.type == "sale"
    expense = Transaction.type == "expense"
    return (
        func.coalesce(func.sum(case((sale, Transaction.amount_paisa), else_=0)), 0),
        func.coalesce(func.sum(case((expense, Transaction.amount_paisa), else_=0)), 0),
        func.count().filter(sale, Transaction.amount_paisa > 0),
        func.coalesce(func.sum(case((sale, Transaction.cost_paisa), else_=0)), 0),
        func.coalesce(func.sum(case((expense, Transaction.stock_paisa), else_=0)), 0),
        func.coalesce(func.sum(case((sale & Transaction.cost_paisa.is_(None), Transaction.amount_paisa),
                                    else_=0)), 0),
    )


def _profit(sales: int, expenses: int, cost: int, stock: int) -> int:
    return sales - cost - (expenses - stock)


def _make_totals(row) -> Totals:
    sales, expenses, count, cost, stock, uncosted = (int(v) for v in row)
    return Totals(sales_paisa=sales, expenses_paisa=expenses, sale_count=count, cost_of_sales_paisa=cost,
                  stock_bought_paisa=stock, profit_paisa=_profit(sales, expenses, cost, stock),
                  uncosted_sales_paisa=uncosted)


def _live(biz_id):
    return (Transaction.business_id == biz_id, Transaction.deleted_at.is_(None))


async def _totals(session, biz_id, start: datetime, end: datetime) -> Totals:
    row = (await session.execute(
        select(*_sums()).where(*_live(biz_id), Transaction.occurred_at >= start, Transaction.occurred_at < end)
    )).one()
    return _make_totals(row)


def _change(before: int, after: int) -> float | None:
    return None if before == 0 else round((after - before) * 100 / abs(before), 1)


async def _by_month(session, biz_id, tz_name: str, first: date, end: datetime,
                    calendar: Calendar) -> dict[str, Totals]:
    """Totals per month from `first`, keyed "YYYY-MM" in the calendar. Summed by day in SQL, then
    into months here, since PostgreSQL does not know Bikram Sambat."""
    local_day = func.date(func.timezone(tz_name, Transaction.occurred_at))
    rows = (await session.execute(
        select(local_day, *_sums()).where(
            *_live(biz_id),
            Transaction.occurred_at >= datetime.combine(first, datetime.min.time(), ZoneInfo(tz_name)),
            Transaction.occurred_at < end)
        .group_by(local_day)
    )).all()
    sums: dict[str, list[int]] = {}
    for day, *values in rows:
        month = cal.key(cal.month_start(day, calendar), calendar)
        sums[month] = [a + int(b) for a, b in zip(sums.get(month, [0] * len(values)), values, strict=True)]
    return {k: _make_totals(v) for k, v in sums.items()}


EMPTY = Totals(sales_paisa=0, expenses_paisa=0)


@router.get("/reports/dashboard", response_model=Dashboard)
async def dashboard(biz: CurrentBiz, session: Session, calendar: Calendar = "ad") -> Dashboard:
    """calendar=bs: months are Bikram Sambat months (keys like "2083-09")."""
    tz = ZoneInfo(biz.tz)
    today = datetime.now(tz).date()
    tomorrow = today + timedelta(days=1)
    month_start = cal.month_start(today, calendar)

    today_totals = await _totals(session, biz.id, *_bounds(tz, today, tomorrow))
    mtd = await _totals(session, biz.id, *_bounds(tz, month_start, tomorrow))
    last_mtd = await _totals(session, biz.id, *_bounds(tz, *cal.same_days_last_month(today, calendar)))

    factor = cal.days_in(month_start, calendar) / cal.day_of_month(today, calendar)
    mtd_profit = mtd.profit_paisa
    estimated_profit = round(mtd_profit * factor)

    first = cal.add_months(month_start, -5, calendar)
    months = await _by_month(session, biz.id, biz.tz, first, _bounds(tz, today, tomorrow)[1], calendar)
    profit_by_month = []
    for i in range(6):
        key = cal.key(cal.add_months(first, i, calendar), calendar)
        current = i == 5
        profit_by_month.append(MonthProfit(
            month=key, profit_paisa=estimated_profit if current else months.get(key, EMPTY).profit_paisa,
            estimated=current))

    owed = Invoice.total_paisa - Invoice.returned_paisa - Invoice.paid_paisa
    collect = (await session.execute(
        select(func.coalesce(func.sum(owed), 0), func.count())
        .where(Invoice.business_id == biz.id, Invoice.direction == "sale", Invoice.status == "unpaid")
    )).one()
    overdue_customers, overdue_paisa = await credit.overdue_summary(session, biz.id, today)
    pay = (await session.execute(
        select(func.coalesce(func.sum(owed), 0), func.count())
        .where(Invoice.business_id == biz.id, Invoice.direction == "purchase", Invoice.status == "accepted")
    )).one()

    return Dashboard(
        today=today_totals,
        month_to_date=MonthToDate(sales_paisa=mtd.sales_paisa, expenses_paisa=mtd.expenses_paisa,
                                  change_vs_last_month_pct=_change(last_mtd.sales_paisa, mtd.sales_paisa),
                                  profit_paisa=mtd.profit_paisa, uncosted_sales_paisa=mtd.uncosted_sales_paisa),
        estimated_month_profit_paisa=estimated_profit,
        profit_change_pct=_change(last_mtd.profit_paisa, mtd_profit),
        to_collect=ToCollect(amount_paisa=int(collect[0]), invoice_count=int(collect[1]),
                             overdue_paisa=overdue_paisa, overdue_customers=overdue_customers),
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
        select(local_day, *_sums()).where(
            *_live(biz.id),
            Transaction.occurred_at >= _bounds(tz, start, end)[0],
            Transaction.occurred_at < _bounds(tz, start, end + timedelta(days=1))[1])
        .group_by(local_day)
    )).all()
    by_day = {r[0]: _make_totals(r[1:]) for r in rows}
    days = []
    for i in range(7):
        d = (start + timedelta(days=i)).isoformat()
        t = by_day.get(d, EMPTY)
        days.append(Day(date=d, sales_paisa=t.sales_paisa, expenses_paisa=t.expenses_paisa,
                        profit_paisa=t.profit_paisa))
    net = sum(d.sales_paisa - d.expenses_paisa for d in days)
    prev = await _totals(session, biz.id, *_bounds(tz, start - timedelta(days=7), start))
    return Weekly(days=days, week_net_paisa=net, change_pct=_change(prev.sales_paisa - prev.expenses_paisa, net))


@router.get("/reports/monthly", response_model=Monthly)
async def monthly(biz: CurrentBiz, session: Session, months: int = 6, calendar: Calendar = "ad") -> Monthly:
    if not 1 <= months <= 24:
        raise AppError(422, "validation_failed", "months must be from 1 to 24.")
    tz = ZoneInfo(biz.tz)
    today = datetime.now(tz).date()
    month_start = cal.month_start(today, calendar)
    first = cal.add_months(month_start, -(months - 1), calendar)
    data = await _by_month(session, biz.id, biz.tz, first, _bounds(tz, today, today + timedelta(days=1))[1],
                           calendar)
    factor = cal.days_in(month_start, calendar) / cal.day_of_month(today, calendar)
    out = []
    for i in range(months):
        key = cal.key(cal.add_months(first, i, calendar), calendar)
        t = data.get(key, EMPTY)
        sales, expenses, profit = t.sales_paisa, t.expenses_paisa, t.profit_paisa
        current = i == months - 1
        if current:
            sales, expenses, profit = round(sales * factor), round(expenses * factor), round(profit * factor)
        out.append(Month(month=key, revenue_paisa=sales, expenses_paisa=expenses, estimated=current,
                         profit_paisa=profit))
    return Monthly(months=out)


class ProductProfit(OutModel):
    product_id: str
    name: str
    unit: str
    quantity_sold: str
    revenue_paisa: int
    cost_paisa: int | None        # null when some of it was sold without a cost price
    profit_paisa: int | None
    margin_pct: float | None


class ProductReport(OutModel):
    start: str
    end: str
    products: list[ProductProfit]  # most profit first; unknown profit last


@router.get("/reports/products", response_model=ProductReport)
async def product_profit(biz: CurrentBiz, session: Session, start: date | None = Query(None, alias="from"),
                         end: date | None = Query(None, alias="to"), calendar: Calendar = "ad") -> ProductReport:
    """What each product sold, earned and cost between two dates (default: this month so far, in
    the calendar). Counts quick sales and issued invoices, less what came back."""
    tz = ZoneInfo(biz.tz)
    today = datetime.now(tz).date()
    start = start or cal.month_start(today, calendar)
    end = end or today
    if end < start or (end - start).days > 366:
        raise AppError(422, "validation_failed", "Choose up to a year, with 'to' on or after 'from'.")
    lo, hi = _bounds(tz, start, end + timedelta(days=1))

    quick = (await session.execute(
        select(Transaction.product_id, func.sum(Transaction.quantity), func.sum(Transaction.amount_paisa),
               func.sum(Transaction.cost_paisa), func.bool_or(Transaction.cost_paisa.is_(None)))
        .where(*_live(biz.id), Transaction.type == "sale", Transaction.invoice_id.is_(None),
               Transaction.product_id.is_not(None), Transaction.occurred_at >= lo, Transaction.occurred_at < hi)
        .group_by(Transaction.product_id)
    )).all()

    kept = InvoiceLine.quantity - InvoiceLine.returned_quantity
    share = kept / InvoiceLine.quantity
    after_discount = case((Invoice.subtotal_paisa > 0, Invoice.total_paisa / func.cast(Invoice.subtotal_paisa, Numeric)),
                          else_=1)
    billed = (await session.execute(
        select(InvoiceLine.product_id, func.sum(kept),
               func.sum(func.round(InvoiceLine.line_total_paisa * after_discount * share)),
               func.sum(func.round(InvoiceLine.cost_paisa * share)), func.bool_or(InvoiceLine.cost_paisa.is_(None)))
        .join(Invoice, Invoice.id == InvoiceLine.invoice_id)
        .where(Invoice.business_id == biz.id, Invoice.direction == "sale",
               Invoice.status.in_(("unpaid", "paid", "returned")), InvoiceLine.product_id.is_not(None),
               Invoice.issued_at >= lo, Invoice.issued_at < hi)
        .group_by(InvoiceLine.product_id)
    )).all()

    sums: dict = {}
    for pid, qty, revenue, cost, unknown in [*quick, *billed]:
        q0, r0, c0, u0 = sums.get(pid, (Decimal(0), 0, 0, False))
        sums[pid] = (q0 + Decimal(qty or 0), r0 + int(revenue or 0), c0 + int(cost or 0), u0 or bool(unknown))
    products = {p.id: p for p in (await session.execute(
        select(Product).where(Product.business_id == biz.id, Product.id.in_(sums))
    )).scalars()} if sums else {}

    out = []
    for pid, (qty, revenue, cost, unknown) in sums.items():
        p = products.get(pid)
        if p is None or qty <= 0:
            continue
        profit = None if unknown else revenue - cost
        out.append(ProductProfit(
            product_id=str(pid), name=p.name, unit=p.unit, quantity_sold=qty_str(qty) or "0",
            revenue_paisa=revenue, cost_paisa=None if unknown else cost, profit_paisa=profit,
            margin_pct=round(profit * 100 / revenue, 1) if profit is not None and revenue > 0 else None))
    out.sort(key=lambda x: (x.profit_paisa is None, -(x.profit_paisa or 0), -x.revenue_paisa))
    return ProductReport(start=start.isoformat(), end=end.isoformat(), products=out)
