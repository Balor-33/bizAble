"""Cost prices, purchases into stock, quantity and reorder suggestions, cash sales,
orders to dealers, and CSV export and import."""

from .test_bills_demo import dealer_and_shop, send
from .test_products_transactions import make_product


async def product(client, owner, p):
    return (await client.get(f"/v1/products/{p['id']}", headers=owner)).json()


async def test_cost_price_and_purchases_into_stock(client, owner):
    rice = await make_product(client, owner, name="Rice", pricePaisa=14500, costPricePaisa=12000, unit="kg",
                              stock="5", lowStockThreshold="2")
    assert rice["costPricePaisa"] == 12000

    r = await client.patch(f"/v1/products/{rice['id']}", json={"costPricePaisa": 12500}, headers=owner)
    assert r.json()["costPricePaisa"] == 12500

    # Buying 10 kg at Rs 118 puts stock in; the cost becomes the average with the 5 kg at Rs 125.
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Stock purchase", "description": "10 kg Rice", "amountPaisa": 118000,
        "productId": rice["id"], "quantity": "10", "unitPricePaisa": 11800, "paymentMethod": "Cash"})
    assert r.status_code == 201, r.text
    purchase = r.json()["transaction"]
    assert purchase["unit"] == "kg" and purchase["productId"] == rice["id"]
    p = await product(client, owner, rice)
    assert p["stock"] == "15" and p["costPricePaisa"] == 12033

    # Without a unit price, the unit cost is the amount over the quantity: 4 kg at Rs 125.
    await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Stock purchase", "description": "Rice", "amountPaisa": 50000,
        "productId": rice["id"], "quantity": "4"})
    p = await product(client, owner, rice)
    assert p["stock"] == "19" and p["costPricePaisa"] == 12131

    # Deleting the purchase takes its stock back out.
    assert (await client.delete(f"/v1/transactions/{purchase['id']}", headers=owner)).status_code == 204
    assert (await product(client, owner, rice))["stock"] == "9"


async def test_purchase_cannot_be_deleted_once_sold(client, owner):
    pen = await make_product(client, owner, name="Pen", pricePaisa=2000, stock="0", lowStockThreshold=None)
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Stock purchase", "description": "Pens", "amountPaisa": 10000,
        "productId": pen["id"], "quantity": "10"})
    purchase = r.json()["transaction"]
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "category": "Sale", "description": "Pens", "amountPaisa": 18000,
        "productId": pen["id"], "quantity": "9"})
    assert r.status_code == 201
    r = await client.delete(f"/v1/transactions/{purchase['id']}", headers=owner)
    assert r.status_code == 409 and r.json()["error"]["code"] == "insufficient_stock"
    # Selling more than there is is refused too.
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "category": "Sale", "description": "Pens", "amountPaisa": 4000,
        "productId": pen["id"], "quantity": "2"})
    assert r.status_code == 409 and r.json()["error"]["available"] == "1"


async def test_usual_quantities_and_suggested_order(client, owner):
    oil = await make_product(client, owner, name="Oil", pricePaisa=32000, unit="l", stock="40",
                             lowStockThreshold="5")
    for q in ("2", "2", "1", "2", "5", "1", "2", "2", "1", "2", "2", "2"):
        r = await client.post("/v1/transactions", headers=owner, json={
            "type": "sale", "category": "Sale", "description": "Oil", "amountPaisa": 32000,
            "productId": oil["id"], "quantity": q})
        assert r.status_code == 201
    p = await product(client, owner, oil)
    # 24 l sold in 30 days is 0.8 l a day; 16 l left lasts beyond a week, so no order yet.
    assert p["soldLast30Days"] == "24" and p["usualQuantities"] == ["2", "1", "5"]
    assert p["stock"] == "16" and p["suggestedOrder"] is None

    # Once low, it suggests enough for two weeks.
    await client.post(f"/v1/products/{oil['id']}/stock-adjustments", headers=owner,
                      json={"delta": "-13", "reason": "damaged"})
    p = await product(client, owner, oil)
    assert p["isLowStock"] and p["suggestedOrder"] == "14"      # 11.2 + 5 - 3 = 13.2 → 14


async def test_cash_sale_needs_no_customer(client, owner):
    rice = await make_product(client, owner, name="Rice", pricePaisa=14500, unit="kg", stock="10")
    body = {"cashSale": True, "lines": [{"productId": rice["id"], "quantity": "1.5"}]}
    r = await client.post("/v1/invoices", json=body, headers=owner)
    assert r.status_code == 201, r.text
    inv = r.json()
    assert inv["status"] == "paid" and inv["paymentMethod"] == "cash" and inv["number"] == "INV-0001"
    assert inv["customer"]["name"] == "Cash customer" and inv["customer"]["phone"] is None
    assert inv["totalPaisa"] == 21750
    assert (await product(client, owner, rice))["stock"] == "8.5"
    dash = (await client.get("/v1/reports/dashboard", headers=owner)).json()
    assert dash["today"]["salesPaisa"] == 21750 and dash["toCollect"]["amountPaisa"] == 0

    # Shared, it is a receipt: the items and "paid", with no pay link.
    text = (await client.post(f"/v1/invoices/{inv['id']}/share", headers=owner)).json()["text"]
    assert "Receipt INV-0001" in text and "Rice: 1.5 kg × Rs 145 = Rs 217.50" in text
    assert "Paid in cash" in text and "/pay/" not in text and "Cash customer" not in text

    # A second one reuses the same "Cash customer".
    r = await client.post("/v1/invoices", json=body, headers=owner)
    assert r.json()["customer"]["id"] == inv["customer"]["id"]
    # Without cashSale a customer is still needed.
    r = await client.post("/v1/invoices", json={"lines": body["lines"]}, headers=owner)
    assert r.status_code == 422
    # A cash sale can still name the customer.
    r = await client.post("/v1/invoices", json={**body, "customer": {"name": "Hari"}}, headers=owner)
    assert r.json()["customer"]["name"] == "Hari" and r.json()["status"] == "paid"


async def test_bill_sets_cost_price(client, owner, dealers):
    rice = await make_product(client, owner, name="Jeera masino rice", pricePaisa=14500, unit="kg", stock="0")
    ram, shop = await dealer_and_shop(client)
    r = await client.post(f"/demo/api/dealers/{ram['id']}/bills", json={
        "shopId": shop["id"], "discount": {"type": "percent", "value": "10"},
        "lines": [{"description": "Jeera masino rice", "quantity": "10", "unit": "kg", "ratePaisa": 12000}]})
    bill = r.json()
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", headers=owner, json={"lines": [
        {"lineId": lines[0]["id"], "action": "add_to_product", "productId": rice["id"]}]})
    assert r.status_code == 200, r.text
    # Rs 120 a kg less the bill's 10% discount.
    p = await product(client, owner, rice)
    assert p["stock"] == "10" and p["costPricePaisa"] == 10800 and p["pricePaisa"] == 14500


async def test_order_from_dealer(client, owner, dealers):
    oil = await make_product(client, owner, name="Mustard oil", pricePaisa=35000, unit="l", stock="1",
                             lowStockThreshold="3")
    ram, shop = await dealer_and_shop(client)
    listed = (await client.get("/v1/dealers", headers=owner)).json()
    ram_row = next(d for d in listed if d["name"] == ram["name"])
    assert ram_row["inPortal"] is True and ram_row["productIds"] == []

    r = await client.post("/v1/orders", headers=owner, json={
        "dealerId": ram_row["id"], "productId": oil["id"], "quantity": "10", "note": "Before Friday"})
    assert r.status_code == 201, r.text
    order = r.json()
    assert order["status"] == "sent" and order["unit"] == "l" and order["inPortal"] is True
    assert "would like to order 10 l of Mustard oil" in order["messageText"]
    assert (await product(client, owner, oil))["onOrder"] == "10"

    # The dealer sees it, and answers with a bill.
    orders = (await client.get(f"/demo/api/dealers/{ram['id']}/orders")).json()
    assert orders[0]["id"] == order["id"] and orders[0]["shopName"] == shop["name"]
    r = await client.post(f"/demo/api/dealers/{ram['id']}/bills", json={
        "shopId": shop["id"], "orderId": order["id"],
        "lines": [{"description": "Mustard oil", "quantity": "10", "unit": "l", "ratePaisa": 32000}]})
    assert r.status_code == 201, r.text
    mine = (await client.get("/v1/orders", headers=owner)).json()[0]
    assert mine["status"] == "billed" and mine["billId"] == r.json()["id"]
    assert (await product(client, owner, oil))["onOrder"] is None
    # The order is answered; a second bill for it is refused.
    r = await client.post(f"/demo/api/dealers/{ram['id']}/bills", json={
        "shopId": shop["id"], "orderId": order["id"],
        "lines": [{"description": "Mustard oil", "quantity": "1", "unit": "l", "ratePaisa": 32000}]})
    assert r.status_code == 409

    # The dealer is now saved for the shop, under the same id, and has supplied nothing yet (not accepted).
    listed = (await client.get("/v1/dealers", headers=owner)).json()
    assert next(d for d in listed if d["name"] == ram["name"])["id"] == mine["dealerId"]

    # Cancelling.
    r = await client.post("/v1/orders", headers=owner, json={"dealerId": mine["dealerId"],
                                                             "description": "Salt", "quantity": "5", "unit": "kg"})
    r = await client.post(f"/v1/orders/{r.json()['id']}/cancel", headers=owner)
    assert r.json()["status"] == "cancelled"
    assert (await client.post(f"/v1/orders/{r.json()['id']}/cancel", headers=owner)).status_code == 409


async def test_csv_export_and_import(client, owner):
    await make_product(client, owner, name="Rice", pricePaisa=14500, costPricePaisa=12000, unit="kg", stock="5",
                       lowStockThreshold="2")
    out = (await client.get("/v1/data/export/products", headers=owner)).json()
    assert out["rows"] == 1 and out["filename"].startswith("bizable-inventory-")
    assert out["csv"].splitlines() == ["name,unit,selling_price,cost_price,stock,low_stock_at,tracks_stock",
                                       "Rice,kg,145.00,120.00,5,2,yes"]

    file = ("Item, Unit, Price (Rs), Cost, Qty\n"
            "Rice,kg,150,125,8\n"
            "Sugar,kgs,\"1,10\",95,20\n"
            "Tea,box,300,,\n"
            "Biscuit,pcs,,10,5\n")
    r = await client.post("/v1/data/import/products", json={"csv": file}, headers=owner)
    assert r.status_code == 200, r.text
    preview = r.json()
    assert [row["action"] for row in preview["rows"]] == ["update", "create", "skip", "skip"]
    assert "Unit “box”" in preview["rows"][2]["problem"] and "Selling price" in preview["rows"][3]["problem"]
    assert preview["ready"] == 2 and preview["committed"] is False
    # Nothing saved yet.
    assert len((await client.get("/v1/products", headers=owner)).json()) == 1

    r = await client.post("/v1/data/import/products", json={"csv": file, "commit": True}, headers=owner)
    assert r.json()["committed"] is True
    products = {p["name"]: p for p in (await client.get("/v1/products", headers=owner)).json()}
    assert products["Rice"]["stock"] == "8" and products["Rice"]["pricePaisa"] == 15000
    assert products["Sugar"]["unit"] == "kg" and products["Sugar"]["pricePaisa"] == 11000
    assert products["Sugar"]["costPricePaisa"] == 9500 and products["Sugar"]["stock"] == "20"

    records = ("date,type,description,product,quantity,amount,payment_method\n"
               "2026-01-05,sold,Rice sale,Rice,2,300,cash\n"
               "05/01/2026,expense,Shop rent,,,5000,\n"
               "2026-01-06,bought,Sugar,Sugar,10,950,esewa\n"
               "2026-01-06,sold,Mystery,Flour,1,100,\n"
               "2026-01-07,refund,Oops,,,10,\n")
    r = await client.post("/v1/data/import/records", json={"csv": records, "commit": True}, headers=owner)
    body = r.json()
    assert body["ready"] == 3 and body["skipped"] == 2, body
    assert "No product called Flour" in body["rows"][3]["problem"]
    items = (await client.get("/v1/transactions?limit=50", headers=owner)).json()["items"]
    imported = [t for t in items if t["source"] == "import"]
    assert len(imported) == 3
    # Imported history does not move stock.
    assert (await client.get("/v1/products", headers=owner)).json()[0]["stock"] in ("8", "20")
    out = (await client.get("/v1/data/export/records", headers=owner)).json()
    assert out["rows"] == 3 and ",purchase,Sugar," in out["csv"]
