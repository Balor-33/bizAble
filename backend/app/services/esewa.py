"""eSewa ePay v2: form signing, response checking and the status API.

The values come from eSewa's integration guides and must be confirmed against
developer.esewa.com.np. With PAYMENT_PROVIDER=simulator, a local page stands in
for eSewa (see routers/simulator.py) and nothing leaves the server.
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
from .money import esewa_amount

log = logging.getLogger("bizable.esewa")

SIMULATOR_SECRET = "bizable-simulator"
# Payments completed on the simulator page: transaction_uuid → total_amount.
SIMULATED: dict[str, str] = {}


def _secret() -> str:
    settings = get_settings()
    if settings.payment_provider == "simulator":
        return settings.esewa_secret_key or SIMULATOR_SECRET
    if not settings.esewa_secret_key:
        raise AppError(503, "payments_not_configured", "Payments are not set up on this server yet.")
    return settings.esewa_secret_key


def sign(message: str, secret: str | None = None) -> str:
    digest = hmac.new((secret or _secret()).encode(), message.encode(), hashlib.sha256).digest()
    return base64.b64encode(digest).decode()


def signed_message(data: dict[str, Any], field_names: str) -> str:
    return ",".join(f"{name}={data[name]}" for name in field_names.split(","))


def form_url() -> str:
    settings = get_settings()
    if settings.payment_provider == "simulator":
        return f"{settings.base_url}/payment-simulator"
    return settings.esewa_form_url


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
    fields["signature"] = sign(signed_message(fields, fields["signed_field_names"]))
    return fields


def decode_response(data_b64: str) -> dict[str, Any]:
    """Decode eSewa's ?data= and check its signature. Raises on anything wrong."""
    try:
        padded = data_b64 + "=" * (-len(data_b64) % 4)
        data = json.loads(base64.b64decode(padded.replace(" ", "+")).decode())
        names = data["signed_field_names"]
        expected = sign(signed_message(data, names))
    except AppError:
        raise
    except Exception as exc:
        raise AppError(400, "invalid_payment_response", "The payment response could not be read.") from exc
    if not hmac.compare_digest(expected, str(data.get("signature", ""))):
        raise AppError(400, "invalid_payment_response", "The payment response signature does not match.")
    return data


@dataclass
class StatusResult:
    status: str                 # COMPLETE, PENDING, NOT_FOUND, CANCELED, AMBIGUOUS, FULL_REFUND, …
    total_amount: str | None
    ref_id: str | None
    raw: dict[str, Any]


async def _status_esewa(transaction_uuid: str, total_paisa: int) -> StatusResult:
    settings = get_settings()
    params = {
        "product_code": settings.esewa_product_code,
        "total_amount": esewa_amount(total_paisa),
        "transaction_uuid": transaction_uuid,
    }
    async with httpx.AsyncClient(timeout=10) as client:
        response = await client.get(settings.esewa_status_url, params=params)
    try:
        body = response.json()
    except ValueError:
        body = {"http_status": response.status_code, "text": response.text[:500]}
    status = str(body.get("status") or ("NOT_FOUND" if response.status_code in (400, 404) else "UNKNOWN"))
    return StatusResult(status=status.upper(), total_amount=_s(body.get("total_amount")),
                        ref_id=_s(body.get("ref_id")), raw=body)


async def _status_simulator(transaction_uuid: str, total_paisa: int) -> StatusResult:
    paid = SIMULATED.get(transaction_uuid)
    if paid is None:
        return StatusResult("NOT_FOUND", None, None, {"simulator": True})
    return StatusResult("COMPLETE", paid, f"SIM-{transaction_uuid[:8].upper()}", {"simulator": True})


def _s(value: Any) -> str | None:
    return None if value is None else str(value)


# Tests replace this with a fake.
status_checker: Callable[[str, int], Awaitable[StatusResult]] | None = None


async def check_status(transaction_uuid: str, total_paisa: int) -> StatusResult:
    if status_checker is not None:
        return await status_checker(transaction_uuid, total_paisa)
    if get_settings().payment_provider == "simulator":
        return await _status_simulator(transaction_uuid, total_paisa)
    return await _status_esewa(transaction_uuid, total_paisa)
