"""eSewa: ePay v2 (web checkout) and Intent (opens the eSewa app on a phone).

Where the calls go is set by ESEWA_MODE (config.py): the stand-in in routers/esewa_standin.py,
eSewa's test servers, or live. Checked against developer.esewa.com.np/pages/Epay and
/pages/Intent in December 2026.
"""

import base64
import hashlib
import hmac
import json
import logging
from dataclasses import dataclass
from typing import Any, Awaitable, Callable

import httpx

from ..config import get_settings
from ..errors import AppError
from . import http
from .money import esewa_amount

log = logging.getLogger("bizable.esewa")

# eSewa's published test (UAT) keys, printed in its public developer docs. Not secrets.
EPAY_TEST_KEY = "8gBm/:&EnhH.1/q"  # ggignore
INTENT_TEST_KEY = "LB0REg8HUSw3MTYrI1s6JTE8Kyc6JyAqJiA3MQ=="  # ggignore

# Intent's status words, mapped onto ePay's so one set of rules settles both.
INTENT_STATUS = {"SUCCESS": "COMPLETE", "BOOKED": "PENDING", "PENDING": "PENDING",
                 "FAILED": "FAILED", "CANCELED": "CANCELED", "REVERTED": "CANCELED"}


def _not_configured() -> AppError:
    return AppError(503, "payments_not_configured", "Payments are not set up on this server yet.")


def epay_key() -> str:
    settings = get_settings()
    if settings.esewa_secret_key:
        return settings.esewa_secret_key
    if settings.esewa_mode == "live":
        raise _not_configured()
    return EPAY_TEST_KEY


def intent_key() -> str:
    settings = get_settings()
    if settings.esewa_intent_key:
        return settings.esewa_intent_key
    if settings.esewa_mode == "live":
        raise _not_configured()
    return INTENT_TEST_KEY


def sign(message: str, key: str) -> str:
    """HMAC-SHA256, base64: eSewa's signature for both flows."""
    return base64.b64encode(hmac.new(key.encode(), message.encode(), hashlib.sha256).digest()).decode()


def text(value: Any) -> str:
    """A field as it goes into the signed message. JSON 100 and 100.0 both read "100"."""
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value)


def signed_message(data: dict[str, Any], field_names: str) -> str:
    return ",".join(f"{name}={text(data[name])}" for name in field_names.split(","))


def signature_ok(data: dict[str, Any], key: str) -> bool:
    try:
        expected = sign(signed_message(data, str(data["signed_field_names"])), key)
    except (KeyError, TypeError):
        return False
    return hmac.compare_digest(expected, str(data.get("signature", "")))


class Unavailable(Exception):
    """eSewa did not answer (timeout, connection refused, not JSON)."""


async def _call(method: str, url: str, **kwargs: Any) -> tuple[int, dict[str, Any]]:
    try:
        async with http.client() as client:
            response = await client.request(method, url, **kwargs)
        return response.status_code, response.json()
    except (httpx.HTTPError, ValueError) as exc:
        raise Unavailable(f"{method} {url}: {exc!r}") from exc


@dataclass
class StatusResult:
    status: str                 # ePay words: COMPLETE, PENDING, NOT_FOUND, CANCELED, FAILED, AMBIGUOUS, …
    total_amount: str | None    # ePay only; Intent's status answer has no amount
    ref_id: str | None
    raw: dict[str, Any]


def _s(value: Any) -> str | None:
    return None if value is None else str(value)


# ---- ePay ---------------------------------------------------------------------------------------

def form_url() -> str:
    return get_settings().epay_form_url


def form_fields(transaction_uuid: str, total_paisa: int) -> dict[str, str]:
    settings = get_settings()
    amount = esewa_amount(total_paisa)
    fields = {
        "amount": amount,
        "tax_amount": "0",
        "product_service_charge": "0",
        "product_delivery_charge": "0",
        "total_amount": amount,
        "transaction_uuid": transaction_uuid,
        "product_code": settings.esewa_product_code,
        "success_url": f"{settings.base_url}/v1/payments/esewa/success/{transaction_uuid}",
        "failure_url": f"{settings.base_url}/v1/payments/esewa/failure/{transaction_uuid}",
        "signed_field_names": "total_amount,transaction_uuid,product_code",
    }
    fields["signature"] = sign(signed_message(fields, fields["signed_field_names"]), epay_key())
    return fields


def decode_response(data_b64: str) -> dict[str, Any]:
    """Decode ePay's ?data= and check its signature. Raises on anything wrong."""
    try:
        padded = data_b64 + "=" * (-len(data_b64) % 4)
        data = json.loads(base64.b64decode(padded.replace(" ", "+")).decode())
    except Exception as exc:
        raise AppError(400, "invalid_payment_response", "The payment response could not be read.") from exc
    if not isinstance(data, dict) or not signature_ok(data, epay_key()):
        raise AppError(400, "invalid_payment_response", "The payment response signature does not match.")
    return data


async def _epay_status(transaction_uuid: str, total_paisa: int) -> StatusResult:
    settings = get_settings()
    params = {"product_code": settings.esewa_product_code, "total_amount": esewa_amount(total_paisa),
              "transaction_uuid": transaction_uuid}
    code, body = await _call("GET", settings.epay_status_url, params=params)
    status = str(body.get("status") or ("NOT_FOUND" if code in (400, 404) else "UNKNOWN")).upper()
    return StatusResult(status=status, total_amount=_s(body.get("total_amount")),
                        ref_id=_s(body.get("ref_id")), raw=body)


# Tests replace this with a fake.
status_checker: Callable[[str, int], Awaitable[StatusResult]] | None = None


async def check_status(transaction_uuid: str, total_paisa: int) -> StatusResult:
    """ePay's status API. Raises Unavailable when eSewa does not answer."""
    if status_checker is not None:
        return await status_checker(transaction_uuid, total_paisa)
    return await _epay_status(transaction_uuid, total_paisa)


# ---- Intent -------------------------------------------------------------------------------------

def intent_amount(paisa: int) -> int | float:
    """The JSON amount: 80000 → 800, 99050 → 990.5. eSewa's examples only show whole rupees."""
    return paisa // 100 if paisa % 100 == 0 else round(paisa / 100, 2)


def _intent_url(action: str) -> str:
    base = get_settings().intent_api_url
    if not base:
        raise _not_configured()
    return f"{base}/{action}"


async def intent_book(transaction_uuid: str, total_paisa: int, properties: dict[str, str]) -> dict[str, Any]:
    """Book a payment. Returns eSewa's data: booking_id, deeplink, correlation_id."""
    settings = get_settings()
    body: dict[str, Any] = {
        "product_code": settings.esewa_intent_product_code,
        "amount": intent_amount(total_paisa),
        "transaction_uuid": transaction_uuid,
        "signed_field_names": "product_code,amount,transaction_uuid",
        "callback_url": f"{settings.base_url}/v1/payments/esewa/intent/callback/{transaction_uuid}",
        "redirect_url": f"{settings.base_url}/v1/payments/esewa/intent/return/{transaction_uuid}",
        "properties": properties,
    }
    body["signature"] = sign(signed_message(body, body["signed_field_names"]), intent_key())
    try:
        _, answer = await _call("POST", _intent_url("book"), json=body)
    except Unavailable as exc:
        log.warning("eSewa Intent booking failed: %s", exc)
        raise AppError(502, "esewa_unavailable", "eSewa could not be reached. Please try again.") from exc
    data = answer.get("data") or {}
    if answer.get("code") != "IP-201" or not data.get("booking_id") or not data.get("deeplink"):
        log.warning("eSewa Intent booking refused: %s", answer)
        raise AppError(502, "esewa_refused", "eSewa did not accept the payment. Please try again.",
                       provider_message=str(answer.get("error_message") or answer.get("message") or ""))
    return data


async def intent_status(booking_id: str, correlation_id: str) -> StatusResult:
    """Intent's status API, answered in ePay's words. Raises Unavailable when eSewa does not answer."""
    body: dict[str, Any] = {"booking_id": booking_id, "product_code": get_settings().esewa_intent_product_code,
                            "correlation_id": correlation_id,
                            "signed_field_names": "booking_id,product_code,correlation_id"}
    body["signature"] = sign(signed_message(body, body["signed_field_names"]), intent_key())
    code, answer = await _call("POST", _intent_url("status"), json=body)
    data = answer.get("data") or {}
    word = str(data.get("status") or "").upper()
    if not word:
        status = "NOT_FOUND" if code in (400, 404) else "UNKNOWN"
    else:
        status = INTENT_STATUS.get(word, "UNKNOWN")
    return StatusResult(status=status, total_amount=None, ref_id=_s(data.get("reference_code")), raw=answer)


def check_callback(body: dict[str, Any]) -> dict[str, Any]:
    """Intent's callback to us. Raises on a missing field or a wrong signature."""
    needed = ("product_code", "amount", "reference_code", "correlation_id", "status", "signature",
              "signed_field_names")
    if any(name not in body for name in needed) or not signature_ok(body, intent_key()):
        raise AppError(400, "invalid_payment_response", "The payment callback signature does not match.")
    return body
