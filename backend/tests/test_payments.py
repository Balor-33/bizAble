import base64
import json
from datetime import UTC, datetime, timedelta

from sqlalchemy import text

from app.db import get_engine
from app.services.esewa import sign, signed_message

from .test_invoices import worked_example


def esewa_redirect_data(transaction_uuid: str, total: str = "990.0", status: str = "COMPLETE",
                        secret: str = "8gBm/:&EnhH.1/q") -> str:
    data = {"transaction_code": "000AWEO", "status": status, "total_amount": total,
            "transaction_uuid": transaction_uuid, "product_code": "EPAYTEST",
            "signed_field_names": "transaction_code,status,total_amount,transaction_uuid,product_code,signed_field_names"}
    data["signature"] = sign(signed_message(data, data["signed_field_names"]), secret)
    return base64.b64encode(json.dumps(data).encode()).decode()


async def start(client, inv):
    token = inv["payUrl"].rsplit("/", 1)[1]
    r = await client.post(f"/v1/public/pay/{token}/esewa")
    assert r.status_code == 201, r.text
    return token, r.json()


async def test_pay_page_and_form(client, owner):
    inv, *_ = await worked_example(client, owner)
    token, form = await start(client, inv)
    f = form["fields"]
    assert form["formUrl"] == "http://test/esewa-standin/api/epay/main/v2/form" and form["flow"] == "epay"
    assert f["total_amount"] == f["amount"] == "990.00" and f["product_code"] == "EPAYTEST"
    assert f["transaction_uuid"] == form["paymentId"]
    assert f["signature"] == sign(f"total_amount=990.00,transaction_uuid={form['paymentId']},product_code=EPAYTEST",
                                  "8gBm/:&EnhH.1/q")
    assert f["success_url"] == f"http://test/v1/payments/esewa/success/{form['paymentId']}"
    public = (await client.get(f"/v1/public/pay/{token}")).json()
    assert public["businessName"] == "Sarita Handicrafts" and public["toName"] == "Sita Gurung"
    assert public["canPay"] is True and "phone" not in json.dumps(public).lower()
    page = await client.get(f"/pay/{token}")
    assert page.status_code == 200 and "Rs 990" in page.text and "9812345678" not in page.text
    # Printed like a bill: number, the amount in words, a stamp the screen reader skips.
    assert inv["number"] in page.text and "Rupees nine hundred ninety only" in page.text
    assert '<div class="stamp unpaid" aria-hidden="true">UNPAID</div>' in page.text
    assert (await client.get("/pay/nope-not-a-token")).status_code == 404


async def test_esewa_success_marks_paid_once(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    token, form = await start(client, inv)
    pid = form["paymentId"]
    fake_esewa.pay(pid)
    data = esewa_redirect_data(pid)
    r = await client.get(f"/v1/payments/esewa/success/{pid}?data={data}")
    assert r.status_code == 303 and r.headers["location"] == f"http://test/pay/{token}?result=paid"
    invoice = (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()
    assert invoice["status"] == "paid" and invoice["paymentMethod"] == "esewa"
    # A repeated redirect changes nothing and does not ask eSewa again.
    calls = len(fake_esewa.calls)
    r = await client.get(f"/v1/payments/esewa/success/{pid}?data={data}")
    assert r.status_code == 303 and len(fake_esewa.calls) == calls
    txns = (await client.get("/v1/transactions", headers=owner)).json()["items"]
    assert len(txns) == 1 and txns[0]["paymentMethod"] == "eSewa"
    notes = (await client.get("/v1/notifications", headers=owner)).json()["items"]
    paid = [n for n in notes if n["type"] == "invoice_paid"]
    assert paid and paid[0]["body"] == "Sita Gurung paid Rs 990 for INV-0001."
    status = (await client.get(f"/v1/payments/{pid}", headers=owner)).json()
    assert status["status"] == "complete" and status["invoiceStatus"] == "paid"
    # Messenger shows it paid.
    await client.post(f"/v1/invoices/{inv['id']}/share", json={"channel": "demo_messenger"}, headers=owner)
    msgs = (await client.get("/demo/api/messenger/conversations/+9779812345678")).json()
    assert msgs[0]["status"] == "paid"


async def test_redirect_alone_does_not_mark_paid(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    token, form = await start(client, inv)
    pid = form["paymentId"]
    # Signed "COMPLETE" redirect, but the status API has not seen the payment.
    r = await client.get(f"/v1/payments/esewa/success/{pid}?data={esewa_redirect_data(pid)}")
    assert r.headers["location"].endswith("?result=pending")
    assert (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()["status"] == "unpaid"


async def test_forged_signature_refused(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    _, form = await start(client, inv)
    pid = form["paymentId"]
    fake_esewa.pay(pid)
    r = await client.get(f"/v1/payments/esewa/success/{pid}?data={esewa_redirect_data(pid, secret='wrong')}")
    assert r.status_code == 400 and r.json()["error"]["code"] == "invalid_payment_response"
    assert (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()["status"] == "unpaid"


async def test_wrong_amount_not_counted(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    _, form = await start(client, inv)
    pid = form["paymentId"]
    fake_esewa.pay(pid, amount="10.0")
    await client.get(f"/v1/payments/esewa/success/{pid}")
    assert (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()["status"] == "unpaid"
    assert (await client.get(f"/v1/payments/{pid}", headers=owner)).json()["status"] == "failed"


async def test_second_completed_payment_is_flagged(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    _, first = await start(client, inv)
    _, second = await start(client, inv)
    fake_esewa.pay(first["paymentId"])
    fake_esewa.pay(second["paymentId"])
    await client.get(f"/v1/payments/esewa/success/{first['paymentId']}")
    await client.get(f"/v1/payments/esewa/success/{second['paymentId']}")
    async with get_engine().connect() as conn:
        rows = (await conn.execute(text(
            "SELECT status, needs_refund FROM payments ORDER BY created_at"))).all()
        txns = (await conn.execute(text("SELECT count(*) FROM transactions"))).scalar_one()
    assert [tuple(r) for r in rows] == [("complete", False), ("complete", True)]
    assert txns == 1


async def test_not_found_expires_after_time_limit(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    _, form = await start(client, inv)
    pid = form["paymentId"]
    assert (await client.get(f"/v1/payments/{pid}", headers=owner)).json()["status"] == "initiated"
    async with get_engine().begin() as conn:
        await conn.execute(text("UPDATE payments SET created_at = :t, last_checked_at = NULL WHERE id = :id"),
                           {"t": datetime.now(UTC) - timedelta(hours=2), "id": pid})
    assert (await client.get(f"/v1/payments/{pid}", headers=owner)).json()["status"] == "expired"


async def test_failure_return_cancels_attempt(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    token, form = await start(client, inv)
    r = await client.get(f"/v1/payments/esewa/failure/{form['paymentId']}")
    assert r.headers["location"] == f"http://test/pay/{token}?result=cancelled"
    assert (await client.get(f"/v1/payments/{form['paymentId']}", headers=owner)).json()["status"] == "canceled"


async def test_cancelled_invoice_cannot_be_paid(client, owner):
    inv, *_ = await worked_example(client, owner)
    await client.post(f"/v1/invoices/{inv['id']}/cancel", headers=owner)
    token = inv["payUrl"].rsplit("/", 1)[1]
    assert (await client.post(f"/v1/public/pay/{token}/esewa")).status_code == 409
    assert (await client.get(f"/v1/public/pay/{token}")).json()["canPay"] is False


async def test_background_check_completes_lost_redirect(client, owner, fake_esewa):
    from app import jobs
    inv, *_ = await worked_example(client, owner)
    _, form = await start(client, inv)
    pid = form["paymentId"]
    fake_esewa.pay(pid)
    async with get_engine().begin() as conn:
        await conn.execute(text("UPDATE payments SET created_at = now() - interval '5 minutes' WHERE id = :id"),
                           {"id": pid})
    await jobs.check_open_payments()
    assert (await client.get(f"/v1/invoices/{inv['id']}", headers=owner)).json()["status"] == "paid"
