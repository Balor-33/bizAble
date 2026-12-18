"""Real profit (cost of goods sold) and customer credit: part payments, balances, reminders."""

from .test_bills_demo import dealer_and_shop, send
from .test_products_transactions import make_product


async def sale(client, owner, p, quantity, amount):
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "category": "Sale", "description": f"{quantity} × {p['name']}", "amountPaisa": amount,
        "productId": p["id"], "quantity": quantity, "paymentMethod": "Cash"})
    assert r.status_code == 201, r.text
    return r.json()["transaction"]


async def today(client, owner):
    return (await client.get("/v1/reports/dashboard", headers=owner)).json()["today"]


async def invoice(client, owner, p, quantity, customer="Hari", customer_id=None):
    who = {"customerId": customer_id} if customer_id else {"customer": {"name": customer}}
    r = await client.post("/v1/invoices", headers=owner, json={
        **who, "lines": [{"productId": p["id"], "quantity": quantity}], "issue": True})
    assert r.status_code == 201, r.text
    return r.json()


async def test_profit_counts_cost_of_goods_not_stock_bought(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, costPricePaisa=10000, stock="0")
    # Buying 10 soaps for Rs 1,000 is not a loss: it is stock.
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Stock purchase", "description": "10 soap", "amountPaisa": 100000,
        "productId": soap["id"], "quantity": "10"})
    assert r.json()["transaction"]["stockPaisa"] == 100000
    t = await sale(client, owner, soap, "4", 60000)
    assert t["costPaisa"] == 40000
    day = await today(client, owner)
    assert day["salesPaisa"] == 60000 and day["expensesPaisa"] == 100000
    assert day["costOfSalesPaisa"] == 40000 and day["stockBoughtPaisa"] == 100000
    assert day["profitPaisa"] == 20000 and day["uncostedSalesPaisa"] == 0

    # Rent is an expense of the day.
    await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Rent", "description": "Rent", "amountPaisa": 5000})
    assert (await today(client, owner))["profitPaisa"] == 15000

    # A product with no cost price: its sales are flagged.
    tea = await make_product(client, owner, name="Tea", pricePaisa=5000, stock="10")
    t = await sale(client, owner, tea, "2", 10000)
    assert t["costPaisa"] is None
    day = await today(client, owner)
    assert day["uncostedSalesPaisa"] == 10000 and day["profitPaisa"] == 25000

    # Per product: soap earned Rs 200 on Rs 600.
    report = (await client.get("/v1/reports/products", headers=owner)).json()["products"]
    assert report[0]["name"] == "Soap" and report[0]["quantitySold"] == "4"
    assert report[0]["profitPaisa"] == 20000 and report[0]["marginPct"] == 33.3
    assert report[1]["name"] == "Tea" and report[1]["profitPaisa"] is None


async def test_part_payments_on_an_invoice(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, costPricePaisa=9000, stock="10")
    inv = await invoice(client, owner, soap, "2")          # Rs 300, cost Rs 180
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={"amountPaisa": 10000}, headers=owner)
    assert r.status_code == 200, r.text
    part = r.json()
    assert part["status"] == "unpaid" and part["paidPaisa"] == 10000 and part["amountDuePaisa"] == 20000
    dash = (await client.get("/v1/reports/dashboard", headers=owner)).json()
    assert dash["toCollect"]["amountPaisa"] == 20000
    txns = (await client.get("/v1/transactions", headers=owner)).json()["items"]
    assert txns[0]["amountPaisa"] == 10000 and txns[0]["costPaisa"] == 6000
    assert txns[0]["description"].endswith("part payment")

    # Part paid: it can't be cancelled any more (a return is the way back).
    r = await client.post(f"/v1/invoices/{inv['id']}/cancel", headers=owner)
    assert r.status_code == 409 and r.json()["error"]["code"] == "partly_paid"
    # More than is owed is refused.
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={"amountPaisa": 30000}, headers=owner)
    assert r.status_code == 422
    # The rest: paid.
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={}, headers=owner)
    assert r.json()["status"] == "paid" and r.json()["paidPaisa"] == 30000 and r.json()["amountDuePaisa"] == 0
    assert (await today(client, owner))["costOfSalesPaisa"] == 18000


async def test_return_on_a_part_paid_invoice_refunds_only_the_overpaid(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, costPricePaisa=9000, stock="10")
    inv = await invoice(client, owner, soap, "2")          # Rs 300
    await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={"amountPaisa": 20000}, headers=owner)
    line = inv["lines"][0]["id"]
    body = {"lines": [{"lineId": line, "quantity": "1"}]}
    # One soap back: the invoice is now worth Rs 150 but Rs 200 was paid, so Rs 50 goes back.
    r = await client.post(f"/v1/invoices/{inv['id']}/returns", json=body, headers=owner)
    assert r.status_code == 422 and "refundMethod" in r.text
    r = await client.post(f"/v1/invoices/{inv['id']}/returns", json={**body, "refundMethod": "Cash"}, headers=owner)
    assert r.status_code == 201, r.text
    after = r.json()["invoice"]
    assert after["status"] == "paid" and after["paidPaisa"] == 15000 and after["amountDuePaisa"] == 0
    refund = (await client.get("/v1/transactions", headers=owner)).json()["items"][0]
    assert refund["amountPaisa"] == -5000 and refund["costPaisa"] == -3000


async def test_customer_balance_account_payment_and_reminder(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=10000, costPricePaisa=6000, stock="20")
    first = await invoice(client, owner, soap, "3")        # Rs 300
    second = await invoice(client, owner, soap, "5", customer_id=first["customer"]["id"])   # Rs 500
    await invoice(client, owner, soap, "1", customer="Sita")
    owing = (await client.get("/v1/customers?owing=true", headers=owner)).json()
    assert [(c["name"], c["unpaidPaisa"]) for c in owing] == [("Hari", 80000), ("Sita", 10000)]
    hari = owing[0]["id"]

    # Rs 400 toward the account pays the oldest bill first.
    r = await client.post(f"/v1/customers/{hari}/payments", json={"amountPaisa": 40000}, headers=owner)
    assert r.status_code == 200, r.text
    st = r.json()
    assert st["balancePaisa"] == 40000
    bills = {b["number"]: b for b in st["bills"]}
    assert bills[first["number"]]["status"] == "paid"
    assert bills[second["number"]]["paidPaisa"] == 10000 and bills[second["number"]]["amountDuePaisa"] == 40000
    assert sorted(p["amountPaisa"] for p in st["payments"]) == [10000, 30000]

    r = await client.post(f"/v1/customers/{hari}/payments", json={"amountPaisa": 50000}, headers=owner)
    assert r.status_code == 422

    text = (await client.post(f"/v1/customers/{hari}/reminder", headers=owner)).json()["text"]
    assert "Namaste Hari" in text and "Rs 400" in text and second["number"] in text and "/pay/" in text
    assert first["number"] not in text

    await client.post(f"/v1/customers/{hari}/payments", json={"amountPaisa": 40000}, headers=owner)
    r = await client.post(f"/v1/customers/{hari}/reminder", headers=owner)
    assert r.status_code == 409


async def test_part_paying_a_dealer_bill(client, owner, dealers):
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop)                  # rice Rs 1,200 + oil Rs 1,600
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    rice = await make_product(client, owner, name="Jeera masino rice", pricePaisa=14500, unit="kg", stock="0")
    r = await client.post(f"/v1/bills/{bill['id']}/accept", headers=owner, json={"lines": [
        {"lineId": lines[0]["id"], "action": "add_to_product", "productId": rice["id"]},
        {"lineId": lines[1]["id"], "action": "no_stock"}]})
    assert r.status_code == 200, r.text

    r = await client.post(f"/v1/bills/{bill['id']}/mark-paid", json={"amountPaisa": 140000}, headers=owner)
    assert r.json()["status"] == "accepted" and r.json()["amountDuePaisa"] == 140000
    paid = (await client.get("/v1/transactions", headers=owner)).json()["items"][0]
    # Rice was 1,200 of the 2,800 bill: that share of the payment bought stock.
    assert paid["stockPaisa"] == 60000
    dealer = next(d for d in (await client.get("/v1/dealers", headers=owner)).json() if d["name"] == ram["name"])
    assert dealer["owedPaisa"] == 140000 and dealer["openBills"] == 1


async def test_sign_in_is_rate_limited_and_errors_keep_their_shape(client):
    for i in range(20):
        r = await client.post("/v1/auth/guest", json={"deviceId": f"device-{i:04d}-abcdefgh"})
        assert r.status_code == 200, r.text
    r = await client.post("/v1/auth/guest", json={"deviceId": "device-9999-abcdefgh"})
    assert r.status_code == 429 and r.json()["error"]["code"] == "rate_limited"
    assert (await client.get("/ping")).json() == {"status": "ok"}


async def test_credit_by_name_and_paid_back_by_esewa(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=10000, costPricePaisa=6000, stock="20")
    # "Hari" on credit twice, no phone either time: one customer who owes for both. An amount
    # with no goods ("हरिलाई ५०० उधारो") is a line with only a description.
    await invoice(client, owner, soap, "2")
    r = await client.post("/v1/invoices", headers=owner, json={
        "customer": {"name": "hari"}, "issue": True,
        "lines": [{"description": "Credit", "quantity": "1", "ratePaisa": 50000}]})
    assert r.status_code == 201, r.text
    owing = (await client.get("/v1/customers?owing=true", headers=owner)).json()
    assert [(c["name"], c["unpaidPaisa"]) for c in owing] == [("Hari", 70000)]

    # Paid back straight into the shop's eSewa.
    r = await client.post(f"/v1/customers/{owing[0]['id']}/payments", headers=owner,
                          json={"amountPaisa": 30000, "method": "esewa"})
    assert r.status_code == 200, r.text
    st = r.json()
    assert st["balancePaisa"] == 40000 and {p["method"] for p in st["payments"]} == {"eSewa"}

    # Two customers of one name: a bill for that name makes a new one rather than guess.
    await client.post("/v1/customers", headers=owner, json={"name": "Sita", "phone": "9801111111"})
    await client.post("/v1/customers", headers=owner, json={"name": "Sita", "phone": "9802222222"})
    await invoice(client, owner, soap, "1", customer="Sita")
    sitas = (await client.get("/v1/customers?q=Sita", headers=owner)).json()
    assert len(sitas) == 3
