"""Business advice: what is going well, what to change, and the figures behind it.

The shop's last 90 days are summed in SQL into a small snapshot of totals (no customer names,
phone numbers or single sales). An AI model (through OpenRouter) reads the snapshot and writes
the advice; when none is available (no key, all busy, slow, a bad answer, or a daily limit) the
rules below write it from the same snapshot. The figures ("facts") are always worked out here,
never by the model, so the numbers shown are exact."""

import hashlib
import json
import time
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy import func, select

from ..config import get_settings
from ..models import Invoice, Product, Transaction
from . import ai

DAYS = 90
WEEKDAYS = {
    "en": ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"],
    "ne": ["आइतबार", "सोमबार", "मंगलबार", "बुधबार", "बिहीबार", "शुक्रबार", "शनिबार"],
}


def rs(paisa: int | float) -> str:
    """रु 1,23,456 (Nepali grouping), whole rupees."""
    n = int(round(paisa / 100))
    sign, s = ("-" if n < 0 else ""), str(abs(n))
    if len(s) > 3:
        head, tail = s[:-3], s[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        s = ",".join(groups) + "," + tail
    return f"रु {sign}{s}"


# ---------------------------------------------------------------- Snapshot --

@dataclass
class ProductLine:
    name: str
    unit: str
    price_paisa: int
    cost_paisa: int | None
    stock: float | None
    low_at: float | None
    sold: float = 0
    revenue_paisa: int = 0
    profit_paisa: int | None = 0
    last_sold: date | None = None

    @property
    def margin(self) -> float | None:
        if self.profit_paisa is None or self.revenue_paisa <= 0:
            return None
        return self.profit_paisa * 100 / self.revenue_paisa

    @property
    def low(self) -> bool:
        return self.stock is not None and self.low_at is not None and self.stock <= self.low_at


@dataclass
class Snapshot:
    shop: str
    location: str
    today: date
    first_record: date | None
    months: list[dict]                       # month, sales, expenses, profit (paisa)
    sales_paisa: int = 0                     # the last 90 days
    expenses_paisa: int = 0
    stock_bought_paisa: int = 0
    cost_of_sales_paisa: int = 0
    uncosted_sales_paisa: int = 0
    sale_count_30: int = 0
    sales_30_paisa: int = 0
    weekday_paisa: list[int] = field(default_factory=lambda: [0] * 7)
    by_method: dict[str, int] = field(default_factory=dict)
    costs_by_category: dict[str, int] = field(default_factory=dict)  # running costs, not stock
    products: list[ProductLine] = field(default_factory=list)
    to_collect_paisa: int = 0
    to_collect_count: int = 0
    overdue_paisa: int = 0
    to_pay_paisa: int = 0
    month_change_pct: float | None = None    # sales this month so far vs the same days last month

    @property
    def profit_paisa(self) -> int:
        return self.sales_paisa - self.cost_of_sales_paisa - (self.expenses_paisa - self.stock_bought_paisa)

    @property
    def days_of_records(self) -> int:
        return 0 if self.first_record is None else (self.today - self.first_record).days + 1

    def for_model(self) -> dict:
        """The snapshot as the model reads it: rupees, no customer data."""
        r = lambda p: round(p / 100)  # noqa: E731
        weeks = max(1, min(DAYS, self.days_of_records) / 7)
        return {
            "shop": {"name": self.shop, "location": self.location or "Nepal", "currency": "NPR (रु)",
                     "days_of_records": self.days_of_records, "today": self.today.isoformat()},
            "last_90_days": {
                "sales": r(self.sales_paisa), "expenses_total": r(self.expenses_paisa),
                "stock_bought": r(self.stock_bought_paisa), "cost_of_goods_sold": r(self.cost_of_sales_paisa),
                "profit": r(self.profit_paisa),
                "sales_of_products_without_cost_price": r(self.uncosted_sales_paisa),
                "running_costs_by_category": {k: r(v) for k, v in
                                              sorted(self.costs_by_category.items(), key=lambda x: -x[1])},
                "sales_by_payment_method": {k: r(v) for k, v in self.by_method.items()},
                "average_weekly_sales_by_weekday": {WEEKDAYS["en"][i]: r(v / weeks)
                                                    for i, v in enumerate(self.weekday_paisa)},
            },
            "last_30_days": {"number_of_sales": self.sale_count_30, "sales": r(self.sales_30_paisa),
                             "average_sale": r(self.sales_30_paisa / self.sale_count_30) if self.sale_count_30 else 0},
            "months": [{k: (r(v) if isinstance(v, int) else v) for k, v in m.items()} for m in self.months],
            "this_month_sales_change_vs_last_month_pct": self.month_change_pct,
            "products": [{
                "name": p.name, "unit": p.unit, "price": r(p.price_paisa),
                "cost_price": None if p.cost_paisa is None else r(p.cost_paisa),
                "in_stock": p.stock, "low_stock_at": p.low_at,
                "sold_90_days": p.sold, "revenue_90_days": r(p.revenue_paisa),
                "profit_90_days": None if p.profit_paisa is None else r(p.profit_paisa),
                "margin_pct": None if p.margin is None else round(p.margin, 1),
                "days_since_last_sale": None if p.last_sold is None else (self.today - p.last_sold).days,
            } for p in self.products],
            "money_owed_to_shop": {"amount": r(self.to_collect_paisa), "unpaid_invoices": self.to_collect_count,
                                   "overdue": r(self.overdue_paisa)},
            "shop_owes_dealers": r(self.to_pay_paisa),
        }


async def snapshot(session, business) -> Snapshot:
    """The shop's last 90 days, summed in SQL."""
    from ..routers import reports  # the same sums as the reports, so the numbers agree

    tz = ZoneInfo(business.timezone)
    today = datetime.now(tz).date()
    start = today - timedelta(days=DAYS - 1)
    lo = datetime.combine(start, datetime.min.time(), tz)
    hi = datetime.combine(today + timedelta(days=1), datetime.min.time(), tz)
    lo30 = datetime.combine(today - timedelta(days=29), datetime.min.time(), tz)
    live = (Transaction.business_id == business.id, Transaction.deleted_at.is_(None))
    sale = Transaction.type == "sale"

    first = (await session.execute(select(func.min(Transaction.occurred_at)).where(*live))).scalar()
    biz = _Biz(business)
    monthly = await reports.monthly(biz, session, months=6)
    dash = await reports.dashboard(biz, session)
    snap = Snapshot(
        shop=business.name, location=business.location, today=today,
        first_record=first.astimezone(tz).date() if first else None,
        months=[{"month": m.month, "sales": m.revenue_paisa, "expenses": m.expenses_paisa,
                 "profit": m.profit_paisa} for m in monthly.months],
        to_collect_paisa=dash.to_collect.amount_paisa, to_collect_count=dash.to_collect.invoice_count,
        overdue_paisa=dash.to_collect.overdue_paisa, to_pay_paisa=dash.to_pay.amount_paisa,
        month_change_pct=dash.month_to_date.change_vs_last_month_pct,
    )
    totals = await reports._totals(session, business.id, lo, hi)
    snap.sales_paisa, snap.expenses_paisa = totals.sales_paisa, totals.expenses_paisa
    snap.stock_bought_paisa, snap.cost_of_sales_paisa = totals.stock_bought_paisa, totals.cost_of_sales_paisa
    snap.uncosted_sales_paisa = totals.uncosted_sales_paisa

    row = (await session.execute(
        select(func.count().filter(Transaction.amount_paisa > 0), func.coalesce(func.sum(Transaction.amount_paisa), 0))
        .where(*live, sale, Transaction.occurred_at >= lo30, Transaction.occurred_at < hi))).one()
    snap.sale_count_30, snap.sales_30_paisa = int(row[0]), int(row[1])

    dow = func.extract("dow", func.timezone(business.timezone, Transaction.occurred_at))
    for d, amount in (await session.execute(
            select(dow, func.sum(Transaction.amount_paisa))
            .where(*live, sale, Transaction.occurred_at >= lo, Transaction.occurred_at < hi).group_by(dow))).all():
        snap.weekday_paisa[int(d)] = int(amount or 0)

    method = func.coalesce(Transaction.payment_method, "Cash")
    for m, amount in (await session.execute(
            select(method, func.sum(Transaction.amount_paisa))
            .where(*live, sale, Transaction.occurred_at >= lo, Transaction.occurred_at < hi).group_by(method))).all():
        snap.by_method[str(m)] = snap.by_method.get(str(m), 0) + int(amount or 0)

    for category, amount in (await session.execute(
            select(Transaction.category, func.sum(Transaction.amount_paisa - Transaction.stock_paisa))
            .where(*live, Transaction.type == "expense", Transaction.occurred_at >= lo, Transaction.occurred_at < hi)
            .group_by(Transaction.category))).all():
        if int(amount or 0) > 0:
            snap.costs_by_category[category or "Other"] = int(amount)

    sold = {p.product_id: p for p in (await reports.product_profit(biz, session, start=start, end=today)).products}
    last_sold = dict((await session.execute(
        select(Transaction.product_id, func.max(Transaction.occurred_at))
        .where(*live, sale, Transaction.product_id.is_not(None)).group_by(Transaction.product_id))).all())
    for p in (await session.execute(
            select(Product).where(Product.business_id == business.id, Product.archived_at.is_(None))
            .order_by(Product.name))).scalars():
        s = sold.get(str(p.id))
        last = last_sold.get(p.id)
        snap.products.append(ProductLine(
            name=p.name, unit=p.unit, price_paisa=p.price_paisa, cost_paisa=p.cost_price_paisa,
            stock=float(p.stock) if p.tracks_stock and p.stock is not None else None,
            low_at=float(p.low_stock_threshold) if p.low_stock_threshold is not None else None,
            sold=float(s.quantity_sold) if s else 0, revenue_paisa=s.revenue_paisa if s else 0,
            profit_paisa=(s.profit_paisa if s else 0), last_sold=last.astimezone(tz).date() if last else None))
    return snap


class _Biz:
    """What the report functions read of a signed-in business."""

    def __init__(self, business):
        self.business = business

    @property
    def id(self):
        return self.business.id

    @property
    def tz(self) -> str:
        return self.business.timezone


# ------------------------------------------------------------------- Facts --

LABELS = {
    "en": {
        "keep": ("You keep", "{pct}% of sales as profit (90 days)"),
        "average": ("Average sale", "{n} sales in the last 30 days"),
        "best_day": ("Best day", "about {amount} of sales on a {day}"),
        "top": ("Earns the most", "{amount} profit in 90 days"),
        "margin": ("Best margin", "{pct}% of its price is profit"),
        "slow": ("Not sold in 30 days", "{amount} of stock at cost waiting"),
        "low": ("Running low", "order soon"),
        "cost": ("Biggest running cost", "{amount} in 90 days"),
        "esewa": ("Paid by eSewa", "{pct}% of sales"),
        "collect": ("Waiting to be paid", "{n} unpaid invoices, {overdue} overdue"),
        "uncosted": ("Sales with no cost price", "profit is shown too high by their cost"),
    },
    "ne": {
        "keep": ("नाफा", "बिक्रीको {pct}% नाफा (९० दिन)"),
        "average": ("औसत बिक्री", "पछिल्ला ३० दिनमा {n} बिक्री"),
        "best_day": ("राम्रो दिन", "{day} लगभग {amount} बिक्री"),
        "top": ("धेरै कमाउने", "९० दिनमा {amount} नाफा"),
        "margin": ("राम्रो मार्जिन", "मूल्यको {pct}% नाफा"),
        "slow": ("३० दिनमा नबिकेको", "लागतमा {amount} को स्टक अड्किएको"),
        "low": ("सकिन लागेको", "चाँडै मगाउनुहोस्"),
        "cost": ("सबैभन्दा ठूलो खर्च", "९० दिनमा {amount}"),
        "esewa": ("eSewa बाट", "बिक्रीको {pct}%"),
        "collect": ("उठ्न बाँकी", "{n} नतिरेका बिल, {overdue} म्याद नाघेको"),
        "uncosted": ("लागत मूल्य नभएको बिक्री", "नाफा त्यति नै बढी देखिएको"),
    },
}


def facts(s: Snapshot, language: str) -> list[dict]:
    """The figures behind the advice, worked out here so they are exact."""
    L = LABELS["ne" if language == "ne" else "en"]
    out: list[dict] = []

    def add(key: str, value: str, **params):
        label, note = L[key]
        out.append({"key": key, "label": label, "value": value, "note": note.format(**params)})

    if s.sales_paisa > 0:
        add("keep", rs(s.profit_paisa), pct=round(s.profit_paisa * 100 / s.sales_paisa))
    if s.sale_count_30:
        add("average", rs(s.sales_30_paisa / s.sale_count_30), n=s.sale_count_30)
    if any(s.weekday_paisa):
        best = max(range(7), key=lambda i: s.weekday_paisa[i])
        weeks = max(1, min(DAYS, s.days_of_records) / 7)
        add("best_day", WEEKDAYS["ne" if language == "ne" else "en"][best],
            amount=rs(s.weekday_paisa[best] / weeks), day=WEEKDAYS["ne" if language == "ne" else "en"][best])
    earners = [p for p in s.products if p.profit_paisa]
    if earners:
        top = max(earners, key=lambda p: p.profit_paisa or 0)
        add("top", top.name, amount=rs(top.profit_paisa or 0))
    margins = [p for p in s.products if p.margin is not None and p.revenue_paisa > 0]
    if margins:
        best = max(margins, key=lambda p: p.margin or 0)
        add("margin", best.name, pct=round(best.margin or 0))
    slow = _slow(s)
    if slow:
        tied = sum((p.cost_paisa or p.price_paisa) * (p.stock or 0) for p in slow)
        add("slow", ", ".join(p.name for p in slow[:4]), amount=rs(tied))
    low = [p for p in s.products if p.low]
    if low:
        add("low", ", ".join(p.name for p in low[:4]))
    if s.costs_by_category:
        category, amount = max(s.costs_by_category.items(), key=lambda x: x[1])
        add("cost", category, amount=rs(amount))
    esewa = sum(v for k, v in s.by_method.items() if "esewa" in k.lower())
    if s.sales_paisa > 0:
        add("esewa", f"{round(esewa * 100 / s.sales_paisa)}%", pct=round(esewa * 100 / s.sales_paisa))
    if s.to_collect_paisa > 0:
        add("collect", rs(s.to_collect_paisa), n=s.to_collect_count, overdue=rs(s.overdue_paisa))
    if s.uncosted_sales_paisa > 0:
        add("uncosted", rs(s.uncosted_sales_paisa))
    return out


def _slow(s: Snapshot) -> list[ProductLine]:
    """In stock, and not sold for 30 days (or never)."""
    return sorted((p for p in s.products if (p.stock or 0) > 0 and
                   (p.last_sold is None or (s.today - p.last_sold).days >= 30)),
                  key=lambda p: -((p.cost_paisa or p.price_paisa) * (p.stock or 0)))


# ------------------------------------------------------------------- Rules --

def rules(s: Snapshot, language: str) -> dict:
    """Advice without the model: a few plain checks on the same snapshot."""
    ne = language == "ne"
    t = (lambda en, np: np if ne else en)  # noqa: E731
    out: list[dict] = []
    if s.sales_paisa == 0:
        return {
            "summary": t("There are no sales in the last 90 days yet. Record each sale and expense for a few "
                         "weeks, and the advice will be about your own shop.",
                         "पछिल्ला ९० दिनमा बिक्री छैन। केही हप्ता हरेक बिक्री र खर्च लेख्नुहोस्, अनि सल्लाह तपाईंकै "
                         "पसलबारे हुनेछ।"),
            "health": "watch", "insights": [],
        }
    margin = s.profit_paisa * 100 / s.sales_paisa
    slow, low = _slow(s), [p for p in s.products if p.low]
    earners = sorted((p for p in s.products if (p.profit_paisa or 0) > 0), key=lambda p: -(p.profit_paisa or 0))
    if earners:
        top = earners[0]
        out.append({"kind": "growth", "priority": 1,
                    "title": t(f"{top.name} earns you the most", f"{top.name} ले सबैभन्दा धेरै कमाउँछ"),
                    "detail": t(f"It made {rs(top.profit_paisa or 0)} profit in 90 days.",
                                f"९० दिनमा {rs(top.profit_paisa or 0)} नाफा भयो।"),
                    "action": t("Keep it in stock and place it where customers see it first.",
                                "यसलाई सधैँ स्टकमा राख्नुहोस् र ग्राहकले पहिले देख्ने ठाउँमा राख्नुहोस्।"),
                    "impact": t("Fewer lost sales of your best earner.", "धेरै कमाउने सामानको बिक्री नछुट्ने।")})
    if low:
        out.append({"kind": "stock", "priority": 1,
                    "title": t("Order before you run out", "सकिनुअघि मगाउनुहोस्"),
                    "detail": ", ".join(p.name for p in low[:4]),
                    "action": t("Order these from your dealer this week.", "यो हप्ता डिलरबाट मगाउनुहोस्।"),
                    "impact": t("No empty shelf when customers ask.", "ग्राहकले माग्दा सामान हुने।")})
    if slow:
        tied = sum((p.cost_paisa or p.price_paisa) * (p.stock or 0) for p in slow)
        out.append({"kind": "stock", "priority": 2,
                    "title": t("Stock that is not selling", "नबिकेको स्टक"),
                    "detail": t(f"{', '.join(p.name for p in slow[:4])}: about {rs(tied)} at cost, not sold in 30 days.",
                                f"{', '.join(p.name for p in slow[:4])}: लागतमा करिब {rs(tied)}, ३० दिनमा बिकेन।"),
                    "action": t("Offer a small discount or a bundle with a best seller, and buy less of them next time.",
                                "अलिकति छुट दिनुहोस् वा धेरै बिक्ने सामानसँग जोडेर बेच्नुहोस्, अर्को पटक कम किन्नुहोस्।"),
                    "impact": t(f"Up to {rs(tied)} back as cash.", f"{rs(tied)} सम्म नगद फिर्ता।")})
    if margin < 15:
        out.append({"kind": "pricing", "priority": 1,
                    "title": t("Profit is thin", "नाफा कम छ"),
                    "detail": t(f"You keep {round(margin)}% of sales as profit.", f"बिक्रीको {round(margin)}% मात्र नाफा।"),
                    "action": t("Check the price of items sold near their cost, and cut a running cost you can do without.",
                                "लागत नजिक बेचिएका सामानको मूल्य हेर्नुहोस्, र नचाहिने खर्च घटाउनुहोस्।"),
                    "impact": t("Each 5% on price is 5% more of every sale kept.", "मूल्यमा ५% ले हरेक बिक्रीमा ५% बढी नाफा।")})
    if s.overdue_paisa > 0:
        out.append({"kind": "cash", "priority": 1,
                    "title": t("Money overdue", "म्याद नाघेको पैसा"),
                    "detail": t(f"{rs(s.overdue_paisa)} of {rs(s.to_collect_paisa)} owed is past its due date.",
                                f"{rs(s.to_collect_paisa)} मध्ये {rs(s.overdue_paisa)} म्याद नाघेको।"),
                    "action": t("Send a reminder with the eSewa pay link from Who owes you.",
                                "उधारोबाट eSewa भुक्तानी लिङ्कसहित सम्झना पठाउनुहोस्।"),
                    "impact": t("Cash back in the shop sooner.", "नगद चाँडो पसलमा।")})
    if s.uncosted_sales_paisa > 0:
        out.append({"kind": "pricing", "priority": 3,
                    "title": t("Add cost prices", "लागत मूल्य थप्नुहोस्"),
                    "detail": t(f"{rs(s.uncosted_sales_paisa)} of sales had no cost price, so profit looks higher than it is.",
                                f"{rs(s.uncosted_sales_paisa)} को बिक्रीमा लागत मूल्य छैन, त्यसैले नाफा बढी देखिन्छ।"),
                    "action": t("Add what you paid for each product in Inventory.", "सामानमा हरेकको किन्दाको मूल्य थप्नुहोस्।"),
                    "impact": t("A true profit figure.", "सही नाफा।")})
    health = "act" if margin < 5 or s.overdue_paisa > s.sales_30_paisa else "watch" if margin < 15 or low else "good"
    summary = t(f"In 90 days you sold {rs(s.sales_paisa)} and kept {rs(s.profit_paisa)} ({round(margin)}%) as profit.",
                f"९० दिनमा {rs(s.sales_paisa)} बिक्री र {rs(s.profit_paisa)} ({round(margin)}%) नाफा।")
    return {"summary": summary, "health": health, "insights": out[:5]}


# ------------------------------------------------------------------- Model --

SYSTEM = """You are BizAble's business advisor for small shops in Nepal (handicrafts, groceries,
clothes, hardware). The owner may not be used to business words: write short, plain sentences.

You get the shop's own figures as JSON (rupees, NPR). Use only those figures: never make up
numbers, customers or products. Name the products. Give advice the owner can act on this week
in a small shop with little cash: stock to order or stop buying, prices, bundles and discounts,
which days to open longer or put out more stock, costs to cut, money to collect (customers pay
invoices by eSewa with a pay link; reminders can be sent from the app), festivals and seasons in
Nepal when they matter. If there are few records, say so and keep it modest.

Answer with a JSON object only:
{
  "summary": "two or three sentences on how the shop is doing",
  "health": "good" | "watch" | "act",
  "insights": [
    {"kind": "growth" | "stock" | "pricing" | "cost" | "cash" | "customers",
     "priority": 1 | 2 | 3,
     "title": "at most 8 words",
     "detail": "what the figures show, with the numbers (1-2 sentences)",
     "action": "exactly what to do (1-2 sentences)",
     "impact": "what it could bring, in rupees where the figures allow (1 sentence)"}
  ]
}
Give 4 to 6 insights, most important first (priority 1 first)."""


def _prompt(s: Snapshot, language: str, question: str | None) -> str:
    lang = ("Write every text field in Nepali (Devanagari script), with amounts as रु 1,234."
            if language == "ne" else "Write in simple English, with amounts as रु 1,234.")
    ask = f'\nThe owner asks: "{question.strip()}". Answer that first, in the summary and the first insight.' \
        if question and question.strip() else ""
    return f"{lang}{ask}\n\nThe shop's figures:\n{json.dumps(s.for_model(), ensure_ascii=False)}"


def _text(value, limit: int) -> str:
    # Some models write the rupee sign with an Arabic letter (رु): put it right.
    return str(value or "").strip().replace("رु", "रु")[:limit]


def _clean(answer: dict) -> dict | None:
    """The model's answer, kept to the shape the app reads; None when it is unusable."""
    summary = _text(answer.get("summary"), 800)
    items = []
    for i in answer.get("insights") or []:
        if not isinstance(i, dict) or not str(i.get("title") or "").strip():
            continue
        kind = str(i.get("kind") or "growth")
        priority = i.get("priority")
        items.append({
            "kind": kind if kind in {"growth", "stock", "pricing", "cost", "cash", "customers"} else "growth",
            "priority": priority if priority in (1, 2, 3) else 2,
            **{k: _text(i.get(k), 400) for k in ("title", "detail", "action", "impact")},
        })
    if not summary or not items:
        return None
    health = answer.get("health")
    return {"summary": summary, "health": health if health in {"good", "watch", "act"} else "watch",
            "insights": sorted(items, key=lambda x: x["priority"])[:6]}


# ------------------------------------------------------------------ Report --

_cache: dict[tuple, tuple[float, dict]] = {}
_used: dict[tuple, int] = {}
CACHE_SECONDS = 6 * 3600


def reset() -> None:
    _cache.clear()
    _used.clear()


async def report(session, business, language: str, question: str | None = None, refresh: bool = False) -> dict:
    s = await snapshot(session, business)
    language = "ne" if language == "ne" else "en"
    base = {"generated_at": datetime.now(ZoneInfo(business.timezone)).isoformat(timespec="seconds"),
            "language": language, "facts": facts(s, language)}
    fingerprint = hashlib.sha256(json.dumps(s.for_model(), sort_keys=True, ensure_ascii=False).encode()).hexdigest()
    key = (business.id, language, (question or "").strip().lower(), fingerprint)
    hit = _cache.get(key)
    if hit and not refresh and time.monotonic() - hit[0] < CACHE_SECONDS:
        return {**base, **hit[1]}

    advice, note, model = None, None, None
    settings = get_settings()
    day, everyone = (business.id, s.today), ("all", s.today)
    if s.sales_paisa == 0:
        pass  # Nothing to read yet: the rules say so, without a model call.
    elif not ai.configured():
        note = "off"
    elif (_used.get(day, 0) >= settings.insights_daily_requests
          or _used.get(everyone, 0) >= settings.insights_daily_total):
        note = "limit"
    else:
        _used[day] = _used.get(day, 0) + 1
        _used[everyone] = _used.get(everyone, 0) + 1
        try:
            answer, model = await ai.ask_json(SYSTEM, _prompt(s, language, question))
            advice = _clean(answer)
        except ai.AdviceUnavailable:
            advice = None
        if advice is None:
            note = "unavailable"
    if advice is not None:
        out = {**advice, "source": "ai", "note": None, "model": ai.short_name(model or "")}
        _cache[key] = (time.monotonic(), out)
        if len(_cache) > 2000:
            _cache.clear()
        return {**base, **out}
    return {**base, **rules(s, language), "source": "rules", "note": note, "model": None}
