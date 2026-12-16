"""A stand-in for eSewa's test servers, for when they cannot be reached.

It follows eSewa's published ePay v2 and Intent rules (developer.esewa.com.np, December
2026) and knows eSewa's published test merchants and keys, so the calls BizAble makes to it
are the calls it makes to eSewa. Switching to eSewa is ESEWA_MODE=test or live; no code
changes. Mounted only with ESEWA_MODE=standin. Its pages say "simulated" and carry no
eSewa branding.

ePay:   POST /api/epay/main/v2/form            the checkout (test ID + MPIN)
        GET  /api/epay/transaction/status/      the status API
Intent: POST /api/client/intent/payment/book    book a payment, get a deeplink
        POST /api/client/intent/payment/status  the status API
        POST /api/client/intent/payment/cancel  cancel a booking
        GET  /app/pay/{booking_id}              what the eSewa app would show (MPIN)
"""

import base64
import json
import logging
import re
import secrets
from datetime import UTC, datetime, timedelta
from decimal import Decimal, InvalidOperation
from typing import Any
from urllib.parse import quote
from uuid import UUID
from zoneinfo import ZoneInfo

from fastapi import APIRouter, BackgroundTasks, Body, Form, Request
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse
from sqlalchemy import select

from ..config import get_settings
from ..deps import Session
from ..models import EsewaStandin
from ..services import esewa, http, money
from .web import templates

log = logging.getLogger("bizable.esewa_standin")
router = APIRouter(prefix="/esewa-standin", include_in_schema=False)

# What eSewa's test servers know: the published test merchants and their keys.
MERCHANTS = {"EPAYTEST": ("epay", esewa.EPAY_TEST_KEY), "INTENT": ("intent", esewa.INTENT_TEST_KEY)}
# eSewa's published test wallets.
TEST_IDS = ("9711111111", "9711111112", "9711111113")
TEST_MPIN = "1122"
EPAY_SESSION_MINUTES = 5       # eSewa: unpaid after 5 minutes, the attempt is gone (NOT_FOUND)
PENDING_MINUTES = 2            # the "stays pending" scenario completes after this
SCENARIOS = {
    "pay": "Payment succeeds",
    "pending": f"Payment stays pending, then completes after {PENDING_MINUTES} minutes",
    "fail": "Payment fails",
}
UUID_RE = re.compile(r"^[A-Za-z0-9-]+$")
SNAKE_RE = re.compile(r"^[a-z0-9]+(_[a-z0-9]+)*$")
NEPAL = ZoneInfo("Asia/Kathmandu")


def _now() -> datetime:
    return datetime.now(UTC)


def _ref_code() -> str:
    return "".join(secrets.choice("0123456789ABCDEFGHJKLMNPQRSTUVWXYZ") for _ in range(7))


def _correlation_id() -> str:
    return "".join(secrets.choice("0123456789ABCDEFGHJKMNPQRSTVWXYZ") for _ in range(26))


def _paisa(value: Any) -> int | None:
    try:
        paisa = money.parse_amount(esewa.text(value))
    except (InvalidOperation, ValueError, AttributeError):
        return None
    return paisa if paisa >= 0 else None


def _display_amount(paisa: int) -> str:
    """ePay's response format: 100000 → "1,000.0", 99050 → "990.5"."""
    if paisa % 100 == 0:
        return f"{paisa // 100:,}.0"
    return f"{Decimal(paisa) / 100:,}"


def _json_amount(text: str) -> int | float:
    return int(text) if re.fullmatch(r"\d+", text) else float(text)


def _url_ok(url: Any) -> bool:
    return isinstance(url, str) and url.startswith(("http://", "https://"))


async def _settle_late(session, row: EsewaStandin) -> None:
    """Apply time-based changes before answering: the pending scenario completing, and an
    abandoned ePay checkout expiring."""
    now = _now()
    if row.status == "PENDING" and row.complete_after and now >= row.complete_after:
        row.status = "COMPLETE" if row.flow == "epay" else "SUCCESS"
        row.ref_code = row.ref_code or _ref_code()
        row.complete_after = None
        await session.commit()
    elif (row.flow == "epay" and row.status == "PENDING" and not row.complete_after
          and now - row.created_at > timedelta(minutes=EPAY_SESSION_MINUTES)):
        row.status = "NOT_FOUND"
        await session.commit()


def _error_page(request: Request, title: str, problems: list[str], status: int = 400) -> HTMLResponse:
    return templates.TemplateResponse(request, "standin_error.html",
                                       {"title": title, "problems": problems}, status_code=status)


# ---- ePay ---------------------------------------------------------------------------------------

def _epay_problems(form: dict[str, Any]) -> list[str]:
    needed = ("amount", "tax_amount", "total_amount", "transaction_uuid", "product_code",
              "product_service_charge", "product_delivery_charge", "success_url", "failure_url",
              "signed_field_names", "signature")
    problems = [f"{name} is missing or empty" for name in needed if not str(form.get(name, "")).strip()]
    if problems:
        return problems
    merchant = MERCHANTS.get(str(form["product_code"]))
    if merchant is None or merchant[0] != "epay":
        problems.append(f"product_code {form['product_code']!r} is not an ePay test merchant")
    if not UUID_RE.match(str(form["transaction_uuid"])):
        problems.append("transaction_uuid may only use letters, digits and hyphens")
    parts = [_paisa(form[name]) for name in ("amount", "tax_amount", "product_service_charge",
                                             "product_delivery_charge", "total_amount")]
    if any(p is None for p in parts):
        problems.append("the amounts must be numbers")
    elif parts[4] != sum(parts[:4]) or not parts[4]:   # type: ignore[operator]
        problems.append("total_amount must be amount + tax_amount + product_service_charge "
                        "+ product_delivery_charge, and more than 0")
    if str(form["signed_field_names"]).split(",")[:3] != ["total_amount", "transaction_uuid", "product_code"]:
        problems.append("signed_field_names must start with total_amount,transaction_uuid,product_code")
    if not (_url_ok(form["success_url"]) and _url_ok(form["failure_url"])):
        problems.append("success_url and failure_url must be http(s) addresses")
    if not problems and not esewa.signature_ok(form, merchant[1]):  # type: ignore[index]
        problems.append("the signature does not match (HMAC-SHA256 of the signed fields with the merchant key)")
    return problems


def _epay_page(request: Request, row: EsewaStandin, error: str | None = None, status: int = 200) -> HTMLResponse:
    return templates.TemplateResponse(request, "standin_epay.html", {
        "row": row, "amount": money.format_rs(row.amount_paisa), "error": error,
        "test_ids": TEST_IDS, "test_mpin": TEST_MPIN, "scenarios": SCENARIOS,
    }, status_code=status)


@router.post("/api/epay/main/v2/form", response_class=HTMLResponse)
async def epay_form(request: Request, session: Session):
    form = {k: v for k, v in (await request.form()).items() if isinstance(v, str)}
    problems = _epay_problems(form)
    if problems:
        return _error_page(request, "eSewa would refuse this payment request", problems)
    row = (await session.execute(select(EsewaStandin).where(
        EsewaStandin.product_code == form["product_code"],
        EsewaStandin.transaction_uuid == form["transaction_uuid"]))).scalar_one_or_none()
    if row is not None:
        await _settle_late(session, row)
        if row.flow != "epay" or row.status not in ("PENDING", "NOT_FOUND") or row.complete_after:
            return _error_page(request, "This transaction_uuid was already used",
                               ["Each payment request needs a new transaction_uuid."], 409)
        row.status, row.created_at = "PENDING", _now()
    else:
        row = EsewaStandin(flow="epay", product_code=form["product_code"],
                           transaction_uuid=form["transaction_uuid"], amount=form["total_amount"],
                           amount_paisa=_paisa(form["total_amount"]), status="PENDING")
        session.add(row)
    row.success_url, row.failure_url = form["success_url"], form["failure_url"]
    await session.commit()
    return _epay_page(request, row)


@router.post("/epay/{row_id}/confirm")
async def epay_confirm(row_id: UUID, request: Request, session: Session, action: str = Form("pay"),
                       esewa_id: str = Form(""), mpin: str = Form(""), scenario: str = Form("pay")):
    row = await session.get(EsewaStandin, row_id)
    if row is None or row.flow != "epay":
        return _error_page(request, "Unknown payment", ["This checkout does not exist."], 404)
    await _settle_late(session, row)
    if row.status != "PENDING" or row.complete_after:
        return _error_page(request, "This checkout is closed",
                           [f"eSewa says this payment is {row.status}. Start a new payment."], 409)
    assert row.success_url and row.failure_url
    if action == "cancel":
        row.status = "NOT_FOUND"
        await session.commit()
        return RedirectResponse(row.failure_url, status_code=303)
    if esewa_id.strip() not in TEST_IDS or mpin.strip() != TEST_MPIN:
        return _epay_page(request, row, "The eSewa ID or MPIN is wrong. Use a test ID and the test MPIN shown.",
                          400)
    if scenario == "pending":
        row.status, row.complete_after = "PENDING", _now() + timedelta(minutes=PENDING_MINUTES)
        await session.commit()
        return RedirectResponse(row.failure_url, status_code=303)   # eSewa: failure_url for PENDING too
    if scenario == "fail":
        row.status = "CANCELED"
        await session.commit()
        return RedirectResponse(row.failure_url, status_code=303)
    row.status, row.ref_code = "COMPLETE", _ref_code()
    await session.commit()
    data = {
        "transaction_code": row.ref_code, "status": "COMPLETE",
        "total_amount": _display_amount(row.amount_paisa), "transaction_uuid": row.transaction_uuid,
        "product_code": row.product_code,
        "signed_field_names": "transaction_code,status,total_amount,transaction_uuid,product_code,signed_field_names",
    }
    data["signature"] = esewa.sign(esewa.signed_message(data, data["signed_field_names"]),
                                   MERCHANTS[row.product_code][1])
    encoded = quote(base64.b64encode(json.dumps(data).encode()).decode(), safe="")
    joiner = "&" if "?" in row.success_url else "?"
    return RedirectResponse(f"{row.success_url}{joiner}data={encoded}", status_code=303)


@router.get("/api/epay/transaction/status/")
async def epay_status(session: Session, product_code: str = "", total_amount: str = "",
                      transaction_uuid: str = ""):
    row = (await session.execute(select(EsewaStandin).where(
        EsewaStandin.flow == "epay", EsewaStandin.product_code == product_code,
        EsewaStandin.transaction_uuid == transaction_uuid))).scalar_one_or_none()
    if row is None or _paisa(total_amount) != row.amount_paisa:
        return JSONResponse({"product_code": product_code, "transaction_uuid": transaction_uuid,
                             "total_amount": float(total_amount) if _paisa(total_amount) is not None else None,
                             "status": "NOT_FOUND", "ref_id": None})
    await _settle_late(session, row)
    return {"product_code": row.product_code, "transaction_uuid": row.transaction_uuid,
            "total_amount": row.amount_paisa / 100, "status": row.status,
            "ref_id": row.ref_code if row.status == "COMPLETE" else None}


# ---- Intent -------------------------------------------------------------------------------------

def _intent_error(code: str, message: str, status: int) -> JSONResponse:
    return JSONResponse({"code": code, "error_message": message}, status_code=status)


def _intent_signature_ok(body: dict[str, Any], needed: tuple[str, ...]) -> bool:
    merchant = MERCHANTS.get(str(body.get("product_code")))
    names = str(body.get("signed_field_names", "")).split(",")
    return (merchant is not None and merchant[0] == "intent" and set(needed) <= set(names)
            and all(n in body for n in names) and esewa.signature_ok(body, merchant[1]))


@router.post("/api/client/intent/payment/book")
async def intent_book(session: Session, body: dict[str, Any] = Body(...)):
    needed = ("product_code", "amount", "transaction_uuid", "signed_field_names", "signature",
              "callback_url", "redirect_url", "properties")
    missing = [name for name in needed if body.get(name) in (None, "")]
    if missing:
        return _intent_error("IP-400", f"Missing {', '.join(missing)}", 400)
    if not _intent_signature_ok(body, ("product_code", "amount", "transaction_uuid")):
        return _intent_error("IP-400", "Invalid Signature", 400)
    paisa = _paisa(body["amount"])
    properties = body["properties"]
    if (not paisa or not UUID_RE.match(str(body["transaction_uuid"])) or not _url_ok(body["callback_url"])
            or not _url_ok(body["redirect_url"]) or not isinstance(properties, dict)
            or not all(SNAKE_RE.match(str(k)) for k in properties)):
        return _intent_error("IP-400", "Invalid request: amount, transaction_uuid, URLs or properties", 400)
    exists = (await session.execute(select(EsewaStandin.id).where(
        EsewaStandin.product_code == body["product_code"],
        EsewaStandin.transaction_uuid == str(body["transaction_uuid"])))).first()
    if exists:
        return _intent_error("IP-409", "Duplicate transaction_uuid", 409)
    row = EsewaStandin(flow="intent", product_code=body["product_code"],
                       transaction_uuid=str(body["transaction_uuid"]), amount=esewa.text(body["amount"]),
                       amount_paisa=paisa, status="BOOKED",
                       booking_id=base64.urlsafe_b64encode(secrets.token_bytes(6)).decode(),
                       correlation_id=_correlation_id(), callback_url=body["callback_url"],
                       redirect_url=body["redirect_url"],
                       properties={str(k): str(v) for k, v in properties.items()})
    session.add(row)
    await session.commit()
    return JSONResponse({"code": "IP-201", "data": {
        "booking_id": row.booking_id, "correlation_id": row.correlation_id,
        "deeplink": f"{get_settings().esewa_standin_url}/app/pay/{row.booking_id}",
    }, "message": "Success"}, status_code=200)


async def _booking(session, body: dict[str, Any]) -> EsewaStandin | None:
    return (await session.execute(select(EsewaStandin).where(
        EsewaStandin.flow == "intent", EsewaStandin.booking_id == str(body.get("booking_id")),
        EsewaStandin.product_code == str(body.get("product_code"))))).scalar_one_or_none()


@router.post("/api/client/intent/payment/status")
async def intent_status(session: Session, body: dict[str, Any] = Body(...)):
    if not _intent_signature_ok(body, ("booking_id", "product_code", "correlation_id")):
        return _intent_error("IP-400", "Invalid Signature", 400)
    row = await _booking(session, body)
    if row is None or row.correlation_id != str(body.get("correlation_id")):
        return _intent_error("IP-404", "Booking not found", 404)
    await _settle_late(session, row)
    return {"code": "IP-201", "data": {
        "booking_id": row.booking_id, "product_code": row.product_code, "status": row.status,
        "correlation_id": row.correlation_id, "transaction_id": row.transaction_uuid,
        "reference_code": row.ref_code,
        "updated_at": row.updated_at.astimezone(NEPAL).strftime("%Y-%m-%d %H:%M:%S"),
    }, "message": "Payment status fetched successfully"}


@router.post("/api/client/intent/payment/cancel")
async def intent_cancel(session: Session, body: dict[str, Any] = Body(...)):
    if not _intent_signature_ok(body, ("booking_id", "product_code")):
        return _intent_error("IP-400", "Invalid Signature", 400)
    row = await _booking(session, body)
    if row is None:
        return _intent_error("IP-404", "Booking not found", 404)
    if row.status != "BOOKED":
        return _intent_error("IP-410", "Transaction already processed", 410)
    row.status = "CANCELED"
    await session.commit()
    return {"code": "IP-210", "data": {"booking_id": row.booking_id, "status": "CANCELED",
                                       "correlation_id": row.correlation_id,
                                       "transaction_id": row.transaction_uuid},
            "message": "Transaction cancelled"}


async def send_callback(url: str, body: dict[str, Any]) -> None:
    """eSewa tells the merchant how a payment ended. Failures are only logged, as eSewa
    expects merchants to use the status API when no callback arrives."""
    try:
        async with http.client() as client:
            response = await client.post(url, json=body)
        if response.status_code >= 400:
            log.warning("stand-in callback to %s answered %s", url, response.status_code)
    except Exception:
        log.warning("stand-in callback to %s failed", url, exc_info=True)


def _callback_body(row: EsewaStandin) -> dict[str, Any]:
    body: dict[str, Any] = {
        "product_code": row.product_code, "amount": _json_amount(row.amount),
        "reference_code": row.ref_code or "", "correlation_id": row.correlation_id, "status": row.status,
        "signed_field_names": "product_code,amount,reference_code,correlation_id,status",
    }
    body["signature"] = esewa.sign(esewa.signed_message(body, body["signed_field_names"]),
                                   MERCHANTS[row.product_code][1])
    return body


def _app_page(request: Request, row: EsewaStandin, error: str | None = None, status: int = 200) -> HTMLResponse:
    return templates.TemplateResponse(request, "standin_app.html", {
        "row": row, "amount": money.format_rs(row.amount_paisa), "error": error,
        "test_mpin": TEST_MPIN, "scenarios": SCENARIOS,
        "details": [(k.replace("_", " ").capitalize(), v) for k, v in (row.properties or {}).items()],
    }, status_code=status)


@router.get("/app/pay/{booking_id}", response_class=HTMLResponse)
async def app_pay(booking_id: str, request: Request, session: Session):
    row = (await session.execute(select(EsewaStandin).where(
        EsewaStandin.flow == "intent", EsewaStandin.booking_id == booking_id))).scalar_one_or_none()
    if row is None:
        return _error_page(request, "Unknown payment", ["This payment link does not exist."], 404)
    await _settle_late(session, row)
    return _app_page(request, row)


@router.post("/app/pay/{booking_id}/confirm")
async def app_confirm(booking_id: str, request: Request, session: Session, background: BackgroundTasks,
                      action: str = Form("pay"), mpin: str = Form(""), scenario: str = Form("pay")):
    row = (await session.execute(select(EsewaStandin).where(
        EsewaStandin.flow == "intent", EsewaStandin.booking_id == booking_id))).scalar_one_or_none()
    if row is None:
        return _error_page(request, "Unknown payment", ["This payment link does not exist."], 404)
    if row.status != "BOOKED":
        return _app_page(request, row, status=409)
    assert row.redirect_url and row.callback_url
    if action == "cancel":
        row.status = "CANCELED"
    elif mpin.strip() != TEST_MPIN:
        return _app_page(request, row, "Wrong MPIN. Use the test MPIN shown.", 400)
    elif scenario == "pending":
        row.status, row.complete_after = "PENDING", _now() + timedelta(minutes=PENDING_MINUTES)
    elif scenario == "fail":
        row.status, row.ref_code = "FAILED", _ref_code()
    else:
        row.status, row.ref_code = "SUCCESS", _ref_code()
    await session.commit()
    background.add_task(send_callback, row.callback_url, _callback_body(row))
    return RedirectResponse(row.redirect_url, status_code=303)
