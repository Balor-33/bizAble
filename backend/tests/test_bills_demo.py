from .test_payments import esewa_redirect_data
from .test_products_transactions import make_product


async def dealer_and_shop(client):
    dealers = (await client.get("/demo/api/dealers")).json()
    shops = (await client.get("/demo/api/shops")).json()
    ram = next(d for d in dealers if d["code"] == "RT")
    shop = next(s for s in shops if s["name"] == "Sarita Handicrafts" and s["hasOwner"])
    return ram, shop


async def send(client, ram, shop, lines=None):
    lines = lines or [
        {"description": "Jeera masino rice", "quantity": "10", "unit": "kg", "ratePaisa": 12000},
        {"description": "Mustard oil", "quantity": "5", "unit": "l", "ratePaisa": 32000},
    ]
    r = await client.post(f"/demo/api/dealers/{ram['id']}/bills", json={"shopId": shop["id"], "lines": lines})
    assert r.status_code == 201, r.text
    return r.json()


async def test_demo_run(client, owner, dealers, fake_esewa):
    rice = await make_product(client, owner, name="Jeera masino rice", pricePaisa=13000, unit="kg", stock="2")
    ram, shop = await dealer_and_shop(client)

    # 1. The dealer sends a bill; the shop gets an alert.
    bill = await send(client, ram, shop)
    assert bill["number"] == "RT-0001" and bill["totalPaisa"] == 280000 and bill["status"] == "pending"
    notes = (await client.get("/v1/notifications", headers=owner)).json()["items"]
    assert notes[0]["type"] == "bill_received" and notes[0]["body"] == "New bill from Ram Traders: Rs 2,800."

    # 2. The owner rejects it; the dealer sees why.
    detail = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()
    assert detail["dealer"]["name"] == "Ram Traders"
    assert detail["lines"][0]["match"] == {"productId": rice["id"], "productName": "Jeera masino rice",
                                           "reason": "same_name"}
    r = await client.post(f"/v1/bills/{bill['id']}/reject", json={"reason": "Wrong quantity"}, headers=owner)
    assert r.status_code == 200 and r.json()["status"] == "rejected"
    assert (await client.get(f"/v1/products/{rice['id']}", headers=owner)).json()["stock"] == "2"
    sent = (await client.get(f"/demo/api/dealers/{ram['id']}/bills")).json()
    assert sent[0]["status"] == "rejected" and sent[0]["rejectReason"] == "Wrong quantity"

    # 3. A corrected bill, accepted: stock goes up, a new product is made, the dealer is told.
    bill = await send(client, ram, shop, [
        {"description": "Jeera masino rice", "quantity": "2", "unit": "dozen", "ratePaisa": 50000},
        {"description": "Mustard oil", "quantity": "5", "unit": "l", "ratePaisa": 32000},
        {"description": "Delivery", "quantity": "1", "unit": "job", "ratePaisa": 10000},
        {"description": "Soap", "quantity": "10", "unit": "pcs", "ratePaisa": 4500},
    ])
    assert bill["number"] == "RT-0002"
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    accept = {"lines": [
        {"lineId": lines[0]["id"], "action": "add_to_product", "productId": rice["id"], "stockQuantity": "24"},
        {"lineId": lines[1]["id"], "action": "create_product", "name": "Mustard oil", "pricePaisa": 35000,
         "lowStockThreshold": "2"},
        {"lineId": lines[2]["id"], "action": "no_stock"},
        # No selling price given: रु 45 paid, sold at रु 56 (25% above, to the rupee).
        {"lineId": lines[3]["id"], "action": "create_product", "name": "Soap"},
    ], "payNow": False}
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json=accept, headers=owner)
    assert r.status_code == 200, r.text
    assert r.json()["bill"]["status"] == "accepted" and r.json()["payment"] is None
    assert (await client.get(f"/v1/products/{rice['id']}", headers=owner)).json()["stock"] == "26"
    oil = next(p for p in (await client.get("/v1/products", headers=owner)).json() if p["name"] == "Mustard oil")
    assert oil["stock"] == "5" and oil["unit"] == "l" and oil["pricePaisa"] == 35000
    soap = next(p for p in (await client.get("/v1/products", headers=owner)).json() if p["name"] == "Soap")
    assert soap["pricePaisa"] == 5600 and soap["stock"] == "10"
    assert (await client.post(f"/v1/bills/{bill['id']}/accept", json=accept, headers=owner)).status_code == 409

    # 4. Pay later: Home shows it under "To pay". Then pay by the dealer's QR.
    dash = (await client.get("/v1/reports/dashboard", headers=owner)).json()
    assert dash["toPay"] == {"amountPaisa": bill["totalPaisa"], "billCount": 1}
    sent = (await client.get(f"/demo/api/dealers/{ram['id']}/bills")).json()
    assert sent[0]["status"] == "accepted" and sent[0]["qrUrl"].endswith("/qr.png")
    qr = await client.get(sent[0]["qrUrl"].replace("http://test", ""))
    assert qr.status_code == 200 and qr.content[:4] == b"\x89PNG"
    token = sent[0]["payUrl"].rsplit("/", 1)[1]
    form = (await client.post(f"/v1/public/pay/{token}/esewa")).json()
    fake_esewa.pay(form["paymentId"])
    await client.get(f"/v1/payments/esewa/success/{form['paymentId']}?data={esewa_redirect_data(form['paymentId'], '2,700.0')}")
    sent = (await client.get(f"/demo/api/dealers/{ram['id']}/bills")).json()
    assert sent[0]["status"] == "paid" and sent[0]["paymentMethod"] == "esewa"
    txns = (await client.get("/v1/transactions?type=expense", headers=owner)).json()["items"]
    assert txns[0]["category"] == "Stock purchase" and txns[0]["amountPaisa"] == bill["totalPaisa"]
    notes = [n["type"] for n in (await client.get("/v1/notifications", headers=owner)).json()["items"]]
    assert "bill_paid" in notes
    assert (await client.get("/v1/reports/dashboard", headers=owner)).json()["toPay"]["amountPaisa"] == 0


async def test_unit_conversion_needs_stock_quantity(client, owner, dealers):
    rice = await make_product(client, owner, name="Rice", pricePaisa=13000, unit="kg", stock="2")
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop, [{"description": "Rice", "quantity": "1", "unit": "packet", "ratePaisa": 1}])
    line = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"][0]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json={"lines": [
        {"lineId": line["id"], "action": "add_to_product", "productId": rice["id"]}]}, headers=owner)
    assert r.status_code == 422 and "kg" in r.json()["error"]["message"]


async def test_only_accepted_bills_can_be_paid_and_pay_now(client, owner, dealers):
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop)
    assert (await client.post(f"/v1/bills/{bill['id']}/mark-paid", headers=owner)).status_code == 409
    assert (await client.post(f"/v1/bills/{bill['id']}/payments/esewa", headers=owner)).status_code == 409
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json={
        "lines": [{"lineId": l["id"], "action": "no_stock"} for l in lines], "payNow": True}, headers=owner)
    payment = r.json()["payment"]
    assert payment["checkoutUrl"] == f"http://test/pay/checkout/{payment['paymentId']}"
    page = await client.get(f"/pay/checkout/{payment['paymentId']}")
    assert page.status_code == 200 and "/esewa-standin/api/epay/main/v2/form" in page.text
    r = await client.post(f"/v1/bills/{bill['id']}/mark-paid", json={"method": "cash"}, headers=owner)
    assert r.json()["status"] == "paid" and r.json()["paymentMethod"] == "cash"


async def test_withdraw_pending_bill(client, owner, dealers):
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop)
    r = await client.post(f"/demo/api/dealers/{ram['id']}/bills/{bill['id']}/withdraw")
    assert r.status_code == 200 and r.json()["status"] == "withdrawn"
    notes = (await client.get("/v1/notifications", headers=owner)).json()["items"]
    assert notes[0]["type"] == "bill_withdrawn" and notes[0]["body"] == "Ram Traders took back bill RT-0001."
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json={
        "lines": [{"lineId": l["id"], "action": "no_stock"} for l in lines]}, headers=owner)
    assert r.status_code == 409
    token = bill["payUrl"].rsplit("/", 1)[1]
    assert (await client.get(f"/v1/public/pay/{token}")).status_code == 404


async def test_demo_pages_render(client, dealers):
    for path in ("/demo", "/demo/dealer", "/demo/messenger", "/"):
        r = await client.get(path)
        assert r.status_code == 200, path
        assert 'href="#main"' in r.text, path
    # The page you are on is marked for screen readers.
    assert '<a href="/demo/dealer" aria-current="page">' in (await client.get("/demo/dealer")).text


def test_amounts_in_words():
    from app.services.money import in_words
    assert in_words(560050) == "Rupees five thousand six hundred and fifty paisa only"
    assert in_words(125000000) == "Rupees twelve lakh fifty thousand only"
    assert in_words(10_000_000_00) == "Rupees one crore only"


async def test_demo_routes_hidden_without_demo_mode(monkeypatch):
    from httpx import ASGITransport, AsyncClient

    from app.config import get_settings
    from app.main import create_app

    monkeypatch.setattr(get_settings(), "demo_mode", False)
    other = create_app()
    async with AsyncClient(transport=ASGITransport(app=other), base_url="http://test") as c:
        assert (await c.get("/demo/api/dealers")).status_code == 404
        assert (await c.get("/demo/dealer")).status_code == 404
