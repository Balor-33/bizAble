"""HTML pages: the public pay page, the eSewa checkout hand-off, the demo web app and,
with PAYMENT_PROVIDER=simulator, a stand-in for eSewa's checkout."""

import base64
import json
from pathlib import Path
from urllib.parse import quote
from uuid import UUID

from fastapi import APIRouter, Form, Request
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

pages = APIRouter(include_in_schema=False)
demo_pages = APIRouter(prefix="/demo", include_in_schema=False)
simulator = APIRouter(include_in_schema=False)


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
        "simulator": get_settings().payment_provider == "simulator",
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


# ---- payment simulator (PAYMENT_PROVIDER=simulator) -------------------------------------------

@simulator.post("/payment-simulator", response_class=HTMLResponse)
async def simulator_page(request: Request):
    form = dict((await request.form()).items())
    message = esewa.signed_message(form, str(form.get("signed_field_names", "")))
    if esewa.sign(message) != form.get("signature"):
        raise AppError(400, "invalid_signature", "The payment form signature does not match.")
    return templates.TemplateResponse(request, "simulator.html", {"f": form})


@simulator.post("/payment-simulator/finish")
async def simulator_finish(transaction_uuid: str = Form(), total_amount: str = Form(),
                           product_code: str = Form(), success_url: str = Form(), failure_url: str = Form(),
                           action: str = Form()):
    base = get_settings().base_url
    if not (success_url.startswith(base) and failure_url.startswith(base)):
        raise AppError(400, "bad_request", "Unknown return address.")
    if action != "pay":
        return RedirectResponse(failure_url, status_code=303)
    esewa.SIMULATED[transaction_uuid] = total_amount
    data = {
        "transaction_code": f"SIM{transaction_uuid[:6].upper()}", "status": "COMPLETE",
        "total_amount": total_amount, "transaction_uuid": transaction_uuid, "product_code": product_code,
        "signed_field_names": "transaction_code,status,total_amount,transaction_uuid,product_code,signed_field_names",
    }
    data["signature"] = esewa.sign(esewa.signed_message(data, data["signed_field_names"]))
    encoded = quote(base64.b64encode(json.dumps(data).encode()).decode(), safe="")
    return RedirectResponse(f"{success_url}?data={encoded}", status_code=303)
