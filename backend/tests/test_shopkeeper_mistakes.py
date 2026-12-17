"""Mistakes a shopkeeper makes in a hurry, found by walking through a day in the shop."""

from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from .test_products_transactions import make_product

KTM = ZoneInfo("Asia/Kathmandu")


async def test_taking_away_more_stock_than_there_is_is_refused(client, owner):
    sugar = await make_product(client, owner, name="Sugar", unit="kg", pricePaisa=13000, stock="20")
    r = await client.post(f"/v1/products/{sugar['id']}/stock-adjustments", headers=owner,
                          json={"delta": "-100", "reason": "correction"})
    assert r.status_code == 409, r.text
    assert r.json()["error"]["message"] == "Only 20 kg of Sugar in stock."
    r = await client.post(f"/v1/products/{sugar['id']}/stock-adjustments", headers=owner,
                          json={"delta": "-20", "reason": "damaged"})
    assert r.status_code == 201, r.text
    assert r.json()["stock"] == "0"


async def test_a_record_dated_days_ahead_is_refused(client, owner):
    ahead = (datetime.now(KTM) + timedelta(days=3)).isoformat()
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "description": "Tea", "category": "Other", "amountPaisa": 3000, "occurredAt": ahead})
    assert r.status_code == 422, r.text
    assert "has not come yet" in r.text
    # A phone clock a few minutes fast is fine.
    soon = (datetime.now(KTM) + timedelta(minutes=5)).isoformat()
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "description": "Tea", "category": "Other", "amountPaisa": 3000, "occurredAt": soon})
    assert r.status_code == 201, r.text
    r = await client.patch(f"/v1/transactions/{r.json()['transaction']['id']}", headers=owner,
                           json={"occurredAt": ahead})
    assert r.status_code == 422, r.text


async def test_a_phone_typed_in_nepali_digits_is_accepted(client, owner):
    r = await client.post("/v1/customers", headers=owner, json={"name": "Sita", "phone": "९८०१२३४५६७"})
    assert r.status_code == 201, r.text
    assert r.json()["phone"] == "+9779801234567"


async def test_a_name_of_only_spaces_is_refused(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=5000, stock="5")
    r = await client.post("/v1/invoices", headers=owner, json={
        "customer": {"name": "   "}, "lines": [{"productId": soap["id"], "quantity": "1"}], "issue": True})
    assert r.status_code == 422, r.text
    r = await client.post("/v1/products", headers=owner, json={"name": "  Rice  ", "pricePaisa": 100})
    assert r.status_code == 201 and r.json()["name"] == "Rice"


async def test_a_delivery_charge_does_not_hide_the_cost_of_the_goods(client, owner):
    rice = await make_product(client, owner, name="Rice", unit="kg", pricePaisa=11000,
                              costPricePaisa=9000, stock="10")
    r = await client.post("/v1/invoices", headers=owner, json={
        "customer": {"name": "Hari"}, "issue": True, "lines": [
            {"productId": rice["id"], "quantity": "5"},
            {"description": "Delivery", "quantity": "1", "ratePaisa": 5000}]})
    assert r.status_code == 201, r.text
    inv = r.json()
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=owner, json={})
    assert r.status_code == 200, r.text
    today = (await client.get("/v1/reports/dashboard", headers=owner)).json()["today"]
    # Rs 600 in, the rice cost Rs 450, delivery costs nothing in goods.
    assert today["salesPaisa"] == 60000
    assert today["costOfSalesPaisa"] == 45000
    assert today["uncostedSalesPaisa"] == 0


async def test_this_months_profit_is_what_was_made_not_a_guess(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, costPricePaisa=10000, stock="10")
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "category": "Sale", "description": "1 soap", "amountPaisa": 15000,
        "productId": soap["id"], "quantity": "1"})
    assert r.status_code == 201, r.text
    dash = (await client.get("/v1/reports/dashboard?calendar=bs", headers=owner)).json()
    assert dash["monthToDate"]["profitPaisa"] == 5000
    assert dash["estimatedMonthProfitPaisa"] == 5000
    assert dash["profitByMonth"][-1] == {**dash["profitByMonth"][-1], "profitPaisa": 5000, "estimated": False}
    months = (await client.get("/v1/reports/monthly?calendar=bs", headers=owner)).json()["months"]
    assert months[-1]["revenuePaisa"] == 15000 and months[-1]["profitPaisa"] == 5000
