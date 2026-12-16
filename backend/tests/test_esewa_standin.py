"""Full payment round trips through the stand-in eSewa, over HTTP, as they run against eSewa:
BizAble signs and sends, the stand-in checks and answers, BizAble checks the answer and the
status API decides."""

import asyncio
import re
from datetime import UTC, datetime, timedelta

import httpx
import pytest
from sqlalchemy import select, text

from app.db import get_engine, sessionmaker
from app.models import Payment
from app.services import esewa, http, payments
from app.services.esewa import INTENT_TEST_KEY, sign, signed_message

from .test_invoices import worked_example

pytestmark = pytest.mark.usefixtures("standin")


def local(url: str) -> str:
    return url.replace("http://test", "")


async def new_invoice(client, owner):
    inv, *_ = await worked_example(client, owner)
    return inv, inv["payUrl"].rsplit("/", 1)[1]


async def invoice_status(client, owner, inv) -> str:
    return (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()["status"]


async def payment_row(payment_id: str) -> Payment:
    async with sessionmaker()() as session:
        return (await session.execute(select(Payment).where(Payment.id == payment_id))).scalar_one()


async def settled(payment_id: str) -> Payment:
    """The stand-in sends its callback after redirecting the payer, as eSewa does: wait for it."""
    for _ in range(50):
        payment = await payment_row(payment_id)
        if payment.status != "initiated" and (payment.raw or {}).get("callback"):
            return payment
        await asyncio.sleep(0.05)
    return payment


# ---- ePay ---------------------------------------------------------------------------------------

async def open_epay(client, token):
    start = (await client.post(f"/v1/public/pay/{token}/esewa")).json()
    page = await client.post(local(start["formUrl"]), data=start["fields"])
    assert page.status_code == 200, page.text
    assert "Simulated eSewa" in page.text and "Rs 990" in page.text
    confirm = re.search(r'action="(/esewa-standin/epay/[^"]+/confirm)"', page.text).group(1)
    return start, confirm


async def test_epay_pays_through_the_standin(client, owner):
    inv, token = await new_invoice(client, owner)
    start, confirm = await open_epay(client, token)

    wrong = await client.post(confirm, data={"esewa_id": "9711111111", "mpin": "0000"})
    assert wrong.status_code == 400 and "MPIN is wrong" in wrong.text

    r = await client.post(confirm, data={"esewa_id": "9711111111", "mpin": "1122", "action": "pay"})
    assert r.status_code == 303
    success = r.headers["location"]
    assert success.startswith(f"http://test/v1/payments/esewa/success/{start['paymentId']}?data=")
    # The signed response decodes with the published test key, in eSewa's "990.5"-style amount.
    data = esewa.decode_response(success.split("data=", 1)[1].replace("%3D", "=").replace("%2B", "+")
                                 .replace("%2F", "/"))
    assert data["status"] == "COMPLETE" and data["total_amount"] == "990.0"

    back = await client.get(local(success))
    assert back.status_code == 303 and back.headers["location"].endswith(f"/pay/{token}?result=paid")
    assert await invoice_status(client, owner, inv) == "paid"
    payment = await payment_row(start["paymentId"])
    assert payment.status == "complete" and payment.provider_status == "COMPLETE" and payment.provider_ref
    notes = [n["type"] for n in (await client.get("/v1/notifications", headers=owner)).json()["items"]]
    assert "invoice_paid" in notes

    # The same transaction_uuid cannot be paid twice.
    again = await client.post(local(start["formUrl"]), data=start["fields"])
    assert again.status_code == 409


async def test_epay_standin_refuses_a_tampered_form(client, owner):
    _, token = await new_invoice(client, owner)
    start = (await client.post(f"/v1/public/pay/{token}/esewa")).json()
    fields = dict(start["fields"], amount="1.00", total_amount="1.00")
    page = await client.post(local(start["formUrl"]), data=fields)
    assert page.status_code == 400 and "signature does not match" in page.text


async def test_epay_cancel_on_the_standin(client, owner):
    inv, token = await new_invoice(client, owner)
    start, confirm = await open_epay(client, token)
    r = await client.post(confirm, data={"action": "cancel"})
    assert r.headers["location"] == f"http://test/v1/payments/esewa/failure/{start['paymentId']}"
    back = await client.get(local(r.headers["location"]))
    assert back.headers["location"].endswith("?result=cancelled")
    assert (await payment_row(start["paymentId"])).status == "canceled"
    assert await invoice_status(client, owner, inv) == "unpaid"


async def test_epay_pending_then_completes(client, owner):
    inv, token = await new_invoice(client, owner)
    start, confirm = await open_epay(client, token)
    r = await client.post(confirm, data={"esewa_id": "9711111112", "mpin": "1122", "scenario": "pending"})
    back = await client.get(local(r.headers["location"]))           # eSewa sends PENDING to failure_url
    assert back.headers["location"].endswith("?result=paid") is False
    assert (await payment_row(start["paymentId"])).status == "initiated"   # still open, not cancelled

    async with get_engine().begin() as conn:                        # two minutes pass at eSewa
        await conn.execute(text("UPDATE esewa_standin SET complete_after = now() - interval '1 second'"))
    async with sessionmaker()() as session:
        payment, _ = await payments.reconcile(session, start["paymentId"])
    assert payment.status == "complete"
    assert await invoice_status(client, owner, inv) == "paid"


async def test_epay_status_api_matches_esewa_shape(client, owner):
    _, token = await new_invoice(client, owner)
    start, _ = await open_epay(client, token)
    r = await client.get("/esewa-standin/api/epay/transaction/status/", params={
        "product_code": "EPAYTEST", "total_amount": "990.00", "transaction_uuid": start["paymentId"]})
    assert r.json() == {"product_code": "EPAYTEST", "transaction_uuid": start["paymentId"],
                        "total_amount": 990.0, "status": "PENDING", "ref_id": None}
    r = await client.get("/esewa-standin/api/epay/transaction/status/", params={
        "product_code": "EPAYTEST", "total_amount": "990.00", "transaction_uuid": "unknown-1"})
    assert r.json()["status"] == "NOT_FOUND"


# ---- Intent -------------------------------------------------------------------------------------

async def open_intent(client, token):
    r = await client.post(f"/v1/public/pay/{token}/esewa", json={"flow": "intent"})
    assert r.status_code == 201, r.text
    start = r.json()
    assert start["flow"] == "intent" and start["deeplink"].startswith("http://test/esewa-standin/app/pay/")
    page = await client.get(local(start["deeplink"]))
    assert page.status_code == 200 and "Simulated eSewa app" in page.text
    assert "INV-0001" in page.text and "Sarita Handicrafts" in page.text and "Rs 990" in page.text
    return start, local(start["deeplink"]) + "/confirm"


async def test_intent_pays_through_the_standin(client, owner):
    inv, token = await new_invoice(client, owner)
    start, confirm = await open_intent(client, token)
    assert (await client.post(confirm, data={"mpin": "9999"})).status_code == 400

    r = await client.post(confirm, data={"mpin": "1122", "action": "pay"})
    assert r.status_code == 303
    assert r.headers["location"] == f"http://test/v1/payments/esewa/intent/return/{start['paymentId']}"
    # The stand-in's signed callback reaches us and settles the invoice.
    payment = await settled(start["paymentId"])
    assert payment.provider == "esewa_intent" and payment.status == "complete"
    assert payment.raw["callback"]["status"] == "SUCCESS" and payment.raw["status"]["data"]["status"] == "SUCCESS"
    invoice = (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()
    assert invoice["status"] == "paid" and invoice["paymentMethod"] == "esewa"
    notes = [n["type"] for n in (await client.get("/v1/notifications", headers=owner)).json()["items"]]
    assert "invoice_paid" in notes

    back = await client.get(local(r.headers["location"]))
    assert back.headers["location"].endswith(f"/pay/{token}?result=paid")
    page = await client.get(local(start["deeplink"]))
    assert "This payment is success" in page.text


@pytest.mark.parametrize("action,scenario,expected,result", [
    ("cancel", "pay", "canceled", "cancelled"),
    ("pay", "fail", "failed", "failed"),
])
async def test_intent_cancel_and_fail(client, owner, action, scenario, expected, result):
    inv, token = await new_invoice(client, owner)
    start, confirm = await open_intent(client, token)
    r = await client.post(confirm, data={"mpin": "1122", "action": action, "scenario": scenario})
    assert (await settled(start["paymentId"])).status == expected
    back = await client.get(local(r.headers["location"]))
    assert back.headers["location"].endswith(f"?result={result}")
    assert await invoice_status(client, owner, inv) == "unpaid"


async def test_intent_forged_callback_refused(client, owner):
    _, token = await new_invoice(client, owner)
    start, _ = await open_intent(client, token)
    booking = (await payment_row(start["paymentId"])).raw["booking"]
    body = {"product_code": "INTENT", "amount": 990, "reference_code": "FAKE123",
            "correlation_id": booking["correlation_id"], "status": "SUCCESS",
            "signed_field_names": "product_code,amount,reference_code,correlation_id,status"}
    body["signature"] = sign(signed_message(body, body["signed_field_names"]), "not-the-key")
    r = await client.post(f"/v1/payments/esewa/intent/callback/{start['paymentId']}", json=body)
    assert r.status_code == 400
    # Correctly signed but eSewa's status API still says BOOKED: not counted.
    body["signature"] = sign(signed_message(body, body["signed_field_names"]), INTENT_TEST_KEY)
    r = await client.post(f"/v1/payments/esewa/intent/callback/{start['paymentId']}", json=body)
    assert r.status_code == 200
    assert (await payment_row(start["paymentId"])).status == "initiated"


async def test_intent_standin_checks_like_esewa(client):
    def signed(body, names):
        body = dict(body, signed_field_names=names)
        body["signature"] = sign(signed_message(body, names), INTENT_TEST_KEY)
        return body

    book = signed({"product_code": "INTENT", "amount": 100, "transaction_uuid": "txn-1",
                   "callback_url": "http://test/cb", "redirect_url": "http://test/back",
                   "properties": {"customer_id": "C1"}}, "product_code,amount,transaction_uuid")
    url = "/esewa-standin/api/client/intent/payment"
    bad = await client.post(f"{url}/book", json=dict(book, amount=1))
    assert bad.status_code == 400 and bad.json() == {"code": "IP-400", "error_message": "Invalid Signature"}
    ok = (await client.post(f"{url}/book", json=book)).json()
    assert ok["code"] == "IP-201" and set(ok["data"]) == {"booking_id", "deeplink", "correlation_id"}
    assert (await client.post(f"{url}/book", json=book)).json()["code"] == "IP-409"

    data = ok["data"]
    status = signed({"booking_id": data["booking_id"], "product_code": "INTENT",
                     "correlation_id": data["correlation_id"]}, "booking_id,product_code,correlation_id")
    answer = (await client.post(f"{url}/status", json=status)).json()
    assert answer["code"] == "IP-201" and answer["data"]["status"] == "BOOKED"
    assert answer["data"]["transaction_id"] == "txn-1"

    cancel = signed({"booking_id": data["booking_id"], "product_code": "INTENT"}, "booking_id,product_code")
    assert (await client.post(f"{url}/cancel", json=cancel)).json()["code"] == "IP-210"
    assert (await client.post(f"{url}/cancel", json=cancel)).json()["code"] == "IP-410"


async def test_bill_pay_with_intent(client, owner, dealers):
    from .test_bills_demo import dealer_and_shop, send
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop)
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json={
        "lines": [{"lineId": l["id"], "action": "no_stock"} for l in lines]}, headers=owner)
    assert r.status_code == 200, r.text
    r = await client.post(f"/v1/bills/{bill['id']}/payments/esewa?flow=intent", headers=owner)
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["flow"] == "intent" and "/esewa-standin/app/pay/" in body["checkoutUrl"]
    page = await client.get(local(body["checkoutUrl"]))
    assert "Ram Traders" in page.text


async def test_esewa_unreachable(client, owner):
    _, token = await new_invoice(client, owner)

    def refuse(request):
        raise httpx.ConnectError("refused", request=request)

    http.transport = httpx.MockTransport(refuse)
    r = await client.post(f"/v1/public/pay/{token}/esewa", json={"flow": "intent"})
    assert r.status_code == 502 and r.json()["error"]["code"] == "esewa_unavailable"
    async with sessionmaker()() as session:
        failed = (await session.execute(select(Payment))).scalar_one()
    assert failed.status == "failed" and failed.provider_status == "NOT_BOOKED"
    # ePay starts without calling eSewa, and its status check simply waits.
    start = (await client.post(f"/v1/public/pay/{token}/esewa")).json()
    async with sessionmaker()() as session:
        payment, _ = await payments.reconcile(session, start["paymentId"])
    assert payment.status == "initiated"
    assert datetime.now(UTC) - payment.created_at < timedelta(minutes=1)
