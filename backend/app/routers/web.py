"""HTML pages: the public pay page, the eSewa checkout hand-off and the demo web app.
The stand-in for eSewa's servers is in esewa_standin.py."""

from pathlib import Path
from uuid import UUID

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response
from fastapi.templating import Jinja2Templates

from ..config import get_settings
from ..deps import Session
from ..errors import AppError, not_found
from ..models import Invoice, Payment
from ..services import esewa, invoices, money, payments
from ..services.ratelimit import limit
from .invoices import qr_png
from .payments import invoice_by_token, public_out

templates = Jinja2Templates(directory=str(Path(__file__).resolve().parent.parent / "web" / "templates"))
templates.env.globals["rs"] = money.format_rs
templates.env.globals["in_words"] = money.in_words


def _day(value: str | None) -> str:
    """"2026-12-17T13:05:00+05:45" → "17 Dec 2026"."""
    if not value:
        return ""
    from datetime import datetime
    d = datetime.fromisoformat(value)
    return f"{d.day} {d.strftime('%b %Y')}"


templates.env.globals["day"] = _day

pages = APIRouter(include_in_schema=False)
demo_pages = APIRouter(prefix="/demo", include_in_schema=False)


@pages.get("/pay/{token}", response_class=HTMLResponse)
async def pay_page(token: str, request: Request, session: Session, result: str | None = None):
    limit(request, "public", 60)
    try:
        invoice, business = await invoice_by_token(session, token)
    except AppError:
        return templates.TemplateResponse(request, "pay_missing.html", status_code=404)
    data = public_out(invoice, business)
    return templates.TemplateResponse(request, "pay.html", {
        "inv": data, "token": token, "result": result, "demo": get_settings().demo_mode,
        "standin": get_settings().esewa_mode == "standin",
    })


@pages.get("/pay/{token}/qr.png")
async def pay_qr(token: str, request: Request, session: Session) -> Response:
    limit(request, "public", 60)
    invoice, _ = await invoice_by_token(session, token)
    return Response(qr_png(invoices.pay_url(invoice) or ""), media_type="image/png",
                    headers={"Cache-Control": "public, max-age=3600"})


@pages.get("/pay/checkout/{payment_id}", response_class=HTMLResponse)
async def checkout(payment_id: UUID, request: Request, session: Session):
    """The app opens this in the browser: it posts the signed form to eSewa straight away."""
    limit(request, "public", 60)
    payment = await session.get(Payment, payment_id)
    if payment is None or payment.provider != "esewa":
        raise not_found("payment")
    invoice = await session.get(Invoice, payment.invoice_id)
    if payment.status != "initiated" or invoice is None or not invoices.payable(invoice):
        return RedirectResponse(f"/pay/{invoice.pay_token}" if invoice and invoice.pay_token else "/", 303)
    return templates.TemplateResponse(request, "checkout.html", {
        "form_url": esewa.form_url(), "fields": esewa.form_fields(str(payment.id), payment.amount_paisa),
        "amount": money.format_rs(payment.amount_paisa),
    })


@pages.get("/", response_class=HTMLResponse)
async def home(request: Request):
    return templates.TemplateResponse(request, "home.html", {"demo": get_settings().demo_mode})


# ---- demo web app ----------------------------------------------------------------------------

@demo_pages.get("", response_class=HTMLResponse)
@demo_pages.get("/", response_class=HTMLResponse)
async def demo_home(request: Request):
    return templates.TemplateResponse(request, "demo_home.html", {})


@demo_pages.get("/dealer", response_class=HTMLResponse)
async def dealer_portal(request: Request):
    return templates.TemplateResponse(request, "dealer.html", {})


@demo_pages.get("/messenger", response_class=HTMLResponse)
async def messenger(request: Request):
    return templates.TemplateResponse(request, "messenger.html", {})
