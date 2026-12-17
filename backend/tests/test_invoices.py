import asyncio
from datetime import date

import nepali_datetime

from app.services.texts import BS_MONTHS

from .conftest import sign_in
from .test_products_transactions import make_product


async def worked_example(client, owner, issue=True, **extra):
    rice = await make_product(client, owner, name="Jeera masino rice", pricePaisa=12000, unit="kg", stock="25",
                              lowStockThreshold="23")
    massage = await make_product(client, owner, name="Head massage", pricePaisa=80000, unit="hour",
                                 tracksStock=False, stock=None, lowStockThreshold=None)
    body = {
        "customer": {"name": "Sita Gurung", "phone": "9812345678"},
        "lines": [
            {"productId": rice["id"], "quantity": "2.5", "unit": "kg"},
            {"productId": massage["id"], "description": "Head massage", "quantity": "1", "ratePaisa": 80000},
        ],
        "discount": {"type": "percent", "value": "10"},
        "issue": issue,
        **extra,
    }
    r = await client.post("/v1/invoices", json=body, headers=owner)
    assert r.status_code == 201, r.text
    return r.json(), rice, massage


async def test_worked_example_totals_rs_990(client, owner):
    inv, rice, _ = await worked_example(client, owner)
    assert inv["number"] == "INV-0001" and inv["status"] == "unpaid"
    assert [l["lineTotalPaisa"] for l in inv["lines"]] == [30000, 80000]
    assert inv["subtotalPaisa"] == 110000 and inv["discountPaisa"] == 11000 and inv["totalPaisa"] == 99000
    assert inv["customer"]["phone"] == "+9779812345678"
    assert inv["lines"][0]["description"] == "Jeera masino rice" and inv["lines"][0]["quantity"] == "2.5"
    assert inv["payUrl"].startswith("http://test/pay/") and len(inv["payUrl"].rsplit("/", 1)[1]) == 22
    # Issuing took the rice out of stock and crossed the low-stock line.
    assert (await client.get(f"/v1/products/{rice['id']}", headers=owner)).json()["stock"] == "22.5"
    types = [n["type"] for n in (await client.get("/v1/notifications", headers=owner)).json()["items"]]
    assert types == ["low_stock"]
    # The customer was saved and owes Rs 990.
    customers = (await client.get("/v1/customers?q=9812", headers=owner)).json()
    assert customers[0]["name"] == "Sita Gurung" and customers[0]["unpaidPaisa"] == 99000
    dash = (await client.get("/v1/reports/dashboard", headers=owner)).json()
    assert dash["toCollect"] == {"amountPaisa": 99000, "invoiceCount": 1, "overduePaisa": 0, "overdueCustomers": 0}
    assert dash["today"]["salesPaisa"] == 0   # money counts when paid


async def test_unit_must_match_product(client, owner):
    rice = await make_product(client, owner, name="Rice", pricePaisa=12000, unit="kg", stock="5")
    r = await client.post("/v1/invoices", json={"customer": {"name": "A"}, "lines": [
        {"productId": rice["id"], "quantity": "1", "unit": "l"}]}, headers=owner)
    assert r.status_code == 422 and "kg" in r.json()["error"]["message"]


async def test_amount_discount_over_subtotal(client, owner):
    r = await client.post("/v1/invoices", json={"customer": {"name": "A"}, "lines": [
        {"description": "Thing", "quantity": "1", "unit": "pcs", "ratePaisa": 1000}],
        "discount": {"type": "amount", "valuePaisa": 1001}}, headers=owner)
    assert r.status_code == 422


async def test_draft_edit_issue_cancel_and_stock(client, owner):
    inv, rice, _ = await worked_example(client, owner, issue=False)
    assert inv["status"] == "draft" and inv["number"] is None
    r = await client.patch(f"/v1/invoices/{inv['id']}", json={"discount": {"type": "amount", "valuePaisa": 10000}},
                           headers=owner)
    assert r.status_code == 200 and r.json()["totalPaisa"] == 100000
    r = await client.patch(f"/v1/invoices/{inv['id']}", json={"lines": [
        {"productId": rice["id"], "quantity": "3"}]}, headers=owner)
    assert r.json()["subtotalPaisa"] == 36000 and r.json()["totalPaisa"] == 26000
    r = await client.post(f"/v1/invoices/{inv['id']}/issue", headers=owner)
    assert r.status_code == 200 and r.json()["number"] == "INV-0001"
    assert (await client.get(f"/v1/products/{rice['id']}", headers=owner)).json()["stock"] == "22"
    r = await client.patch(f"/v1/invoices/{inv['id']}", json={"note": "x"}, headers=owner)
    assert r.status_code == 409
    assert (await client.post(f"/v1/invoices/{inv['id']}/issue", headers=owner)).status_code == 409
    r = await client.post(f"/v1/invoices/{inv['id']}/cancel", headers=owner)
    assert r.status_code == 200 and r.json()["status"] == "cancelled"
    assert (await client.get(f"/v1/products/{rice['id']}", headers=owner)).json()["stock"] == "25"
    history = (await client.get(f"/v1/products/{rice['id']}/stock-adjustments", headers=owner)).json()
    assert [h["reason"] for h in history][:2] == ["invoice_cancelled", "invoice_issued"]
    assert history[0]["invoiceNumber"] == "INV-0001"
    # Numbers are never reused.
    again, *_ = await worked_example_again(client, owner, rice)
    assert again["number"] == "INV-0002"


async def worked_example_again(client, owner, rice):
    r = await client.post("/v1/invoices", json={"customer": {"name": "B"}, "lines": [
        {"productId": rice["id"], "quantity": "1"}], "issue": True}, headers=owner)
    return (r.json(),)


async def test_insufficient_stock_on_issue(client, owner):
    tote = await make_product(client, owner, stock="1")
    body = {"customer": {"name": "A"}, "lines": [{"productId": tote["id"], "quantity": "2"}], "issue": True}
    r = await client.post("/v1/invoices", json=body, headers=owner)
    assert r.status_code == 409 and r.json()["error"]["available"] == "1"
    # Nothing was saved: no invoice and no number used.
    assert (await client.get("/v1/invoices", headers=owner)).json()["items"] == []
    # Nothing is sold beyond stock, even when an older app asks to.
    r = await client.post("/v1/invoices", json={**body, "allowNegativeStock": True}, headers=owner)
    assert r.status_code == 409
    r = await client.post("/v1/invoices", json={**body, "lines": [{"productId": tote["id"], "quantity": "1"}]},
                          headers=owner)
    assert r.status_code == 201 and r.json()["number"] == "INV-0001"


async def test_two_issues_cannot_both_spend_the_last_item(client, owner):
    tote = await make_product(client, owner, stock="1")
    drafts = []
    for name in ("A", "B"):
        r = await client.post("/v1/invoices", json={"customer": {"name": name}, "lines": [
            {"productId": tote["id"], "quantity": "1"}]}, headers=owner)
        drafts.append(r.json()["id"])
    results = await asyncio.gather(*[client.post(f"/v1/invoices/{d}/issue", headers=owner) for d in drafts])
    assert sorted(r.status_code for r in results) == [200, 409]
    assert (await client.get(f"/v1/products/{tote['id']}", headers=owner)).json()["stock"] == "0"


async def test_cash_payment_records_one_sale(client, owner):
    inv, *_ = await worked_example(client, owner)
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={"method": "cash"}, headers=owner)
    assert r.status_code == 200 and r.json()["status"] == "paid" and r.json()["paymentMethod"] == "cash"
    assert (await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=owner)).status_code == 409
    assert (await client.post(f"/v1/invoices/{inv['id']}/cancel", headers=owner)).status_code == 409
    txns = (await client.get("/v1/transactions", headers=owner)).json()["items"]
    assert len(txns) == 1 and txns[0]["amountPaisa"] == 99000 and txns[0]["invoiceId"] == inv["id"]
    assert txns[0]["source"] == "invoice" and txns[0]["paymentMethod"] == "Cash"
    # A record from an invoice cannot be edited or deleted.
    assert (await client.delete(f"/v1/transactions/{txns[0]['id']}", headers=owner)).status_code == 409
    dash = (await client.get("/v1/reports/dashboard", headers=owner)).json()
    assert dash["today"]["salesPaisa"] == 99000 and dash["toCollect"]["amountPaisa"] == 0


async def test_share_text_qr_and_messenger(client, owner):
    inv, *_ = await worked_example(client, owner)
    r = await client.post(f"/v1/invoices/{inv['id']}/share", json={"channel": "demo_messenger"}, headers=owner)
    share = r.json()
    assert r.status_code == 200
    # The owner's calendar is Bikram Sambat unless they choose AD.
    due = nepali_datetime.date.from_datetime_date(date.fromisoformat(inv["dueOn"]))
    assert share["text"].splitlines() == [
        "Sarita Handicrafts — Bill INV-0001", "For: Sita Gurung (9812345678)", "Amount to pay: Rs 990",
        f"Please pay by: {due.day} {BS_MONTHS['en'][due.month - 1]} {due.year}",
        f"Pay with eSewa: {inv['payUrl']}",
    ]
    qr = await client.get(f"/v1/invoices/{inv['id']}/qr.png", headers=owner)
    assert qr.status_code == 200 and qr.content[:4] == b"\x89PNG"
    convos = (await client.get("/demo/api/messenger/conversations")).json()
    assert convos[0]["name"] == "Sita Gurung" and convos[0]["unpaid"] == 1
    msgs = (await client.get("/demo/api/messenger/conversations/+9779812345678")).json()
    assert msgs[0]["number"] == "INV-0001" and msgs[0]["totalText"] == "Rs 990" and msgs[0]["status"] == "unpaid"


async def test_other_owner_cannot_touch_invoice(client, owner):
    inv, *_ = await worked_example(client, owner)
    other = await sign_in(client, sub="ram", email="ram@example.com", name="Ram")
    await client.post("/v1/business", json={"name": "Ram Store"}, headers=other)
    assert (await client.get(f"/v1/invoices/{inv['id']}", headers=other)).status_code == 404
    assert (await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=other)).status_code == 404
