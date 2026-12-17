"""Average cost price, and due dates with overdue credit."""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from app.services import credit

from .test_bills_demo import dealer_and_shop, send
from .test_products_transactions import make_product
from .test_profit_credit import invoice, sale

KTM = ZoneInfo("Asia/Kathmandu")


async def buy(client, owner, p, quantity, amount):
    r = await client.post("/v1/transactions", headers=owner, json={
        "type": "expense", "category": "Stock purchase", "description": f"{quantity} {p['name']}",
        "amountPaisa": amount, "productId": p["id"], "quantity": quantity})
    assert r.status_code == 201, r.text
    return r.json()["product"]


async def test_cost_price_is_the_average_of_what_is_on_the_shelf(client, owner):
    rice = await make_product(client, owner, name="Rice", unit="kg", pricePaisa=15000, stock="0")
    assert (await buy(client, owner, rice, "10", 100000))["costPricePaisa"] == 10000
    # 10 kg at Rs 100 and 10 kg at Rs 120: Rs 110 a kg, not the latest price.
    assert (await buy(client, owner, rice, "10", 120000))["costPricePaisa"] == 11000
    t = await sale(client, owner, rice, "5", 75000)
    assert t["costPaisa"] == 55000
    # Selling does not change the average; 15 kg left at Rs 110, 5 kg more at Rs 90.
    assert (await buy(client, owner, rice, "5", 45000))["costPricePaisa"] == 10500


async def test_a_dealer_bill_averages_the_cost_too(client, owner, dealers):
    ram, shop = await dealer_and_shop(client)
    oil = await make_product(client, owner, name="Mustard oil", unit="l", pricePaisa=36000,
                             costPricePaisa=30000, stock="5")
    bill = await send(client, ram, shop, [
        {"description": "Mustard oil", "quantity": "5", "unit": "l", "ratePaisa": 34000}])
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", headers=owner, json={"lines": [
        {"lineId": lines[0]["id"], "action": "add_to_product", "productId": oil["id"]}]})
    assert r.status_code == 200, r.text
    # 5 l at Rs 300 and 5 l at Rs 340.
    product = (await client.get(f"/v1/products/{oil['id']}", headers=owner)).json()
    assert product["costPricePaisa"] == 32000


async def test_invoices_are_due_in_a_week_and_can_be_moved(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, stock="10")
    today = datetime.now(KTM).date()
    inv = await invoice(client, owner, soap, "2", customer="Sita")
    assert inv["dueOn"] == (today + timedelta(days=7)).isoformat() and inv["overdueDays"] == 0

    # A chosen due date is kept.
    r = await client.post("/v1/invoices", headers=owner, json={
        "customer": {"name": "Gita"}, "lines": [{"productId": soap["id"], "quantity": "1"}],
        "dueOn": (today + timedelta(days=7)).isoformat(), "issue": True})
    assert r.json()["dueOn"] == (today + timedelta(days=7)).isoformat()

    # Moving it into the past makes it overdue.
    r = await client.patch(f"/v1/invoices/{inv['id']}", headers=owner,
                           json={"dueOn": (today - timedelta(days=3)).isoformat()})
    assert r.status_code == 200, r.text
    assert r.json()["overdueDays"] == 3
    # Nothing else about an issued invoice changes.
    r = await client.patch(f"/v1/invoices/{inv['id']}", headers=owner, json={"note": "x"})
    assert r.status_code == 409

    overdue = (await client.get("/v1/invoices?overdue=true", headers=owner)).json()["items"]
    assert [i["number"] for i in overdue] == [inv["number"]]

    owing = (await client.get("/v1/customers?owing=true", headers=owner)).json()
    assert owing[0]["name"] == "Sita" and owing[0]["overduePaisa"] == 30000
    assert owing[1]["name"] == "Gita" and owing[1]["overduePaisa"] == 0

    statement = (await client.get(f"/v1/customers/{inv['customer']['id']}/statement", headers=owner)).json()
    assert statement["overduePaisa"] == 30000 and statement["bills"][0]["overdueDays"] == 3
    text = (await client.post(f"/v1/customers/{inv['customer']['id']}/reminder", headers=owner)).json()["text"]
    assert "was due" in text

    collect = (await client.get("/v1/reports/dashboard", headers=owner)).json()["toCollect"]
    assert collect["overduePaisa"] == 30000 and collect["overdueCustomers"] == 1

    # Paid in full, it is no longer overdue.
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=owner, json={})
    assert r.json()["overdueDays"] == 0
    assert (await client.get("/v1/invoices?overdue=true", headers=owner)).json()["items"] == []


async def test_a_weekly_reminder_about_overdue_credit(client, owner):
    soap = await make_product(client, owner, name="Soap", pricePaisa=15000, stock="10")
    inv = await invoice(client, owner, soap, "2", customer="Sita")
    today = datetime.now(KTM).date()
    await client.patch(f"/v1/invoices/{inv['id']}", headers=owner,
                       json={"dueOn": (today - timedelta(days=1)).isoformat()})

    sunday = today + timedelta(days=(6 - today.weekday()) % 7 or 7)
    early = datetime(sunday.year, sunday.month, sunday.day, 7, tzinfo=KTM).astimezone(UTC)
    assert await credit.remind_overdue(early) == 0          # before 9 in the morning
    monday = early + timedelta(days=1, hours=3)
    assert await credit.remind_overdue(monday) == 0         # not a Sunday
    morning = early + timedelta(hours=3)
    assert await credit.remind_overdue(morning) == 1
    assert await credit.remind_overdue(morning + timedelta(hours=1)) == 0   # once that day

    notes = (await client.get("/v1/notifications", headers=owner)).json()["items"]
    overdue = [n for n in notes if n["type"] == "credit_overdue"]
    assert len(overdue) == 1
    assert "1" in overdue[0]["body"] and "Rs 300" in overdue[0]["body"]


async def test_months_in_bikram_sambat(client, owner):
    import nepali_datetime

    today = datetime.now(KTM).date()
    bs = nepali_datetime.date.from_datetime_date(today)
    key = f"{bs.year:04d}-{bs.month:02d}"
    await client.post("/v1/transactions", headers=owner, json={
        "type": "sale", "category": "Sale", "description": "Tea", "amountPaisa": 5000})
    months = (await client.get("/v1/reports/monthly?calendar=bs", headers=owner)).json()["months"]
    assert len(months) == 6 and months[-1]["month"] == key and not months[-1]["estimated"]
    assert months[-1]["revenuePaisa"] >= 5000
    dash = (await client.get("/v1/reports/dashboard?calendar=bs", headers=owner)).json()
    assert dash["profitByMonth"][-1]["month"] == key and dash["monthToDate"]["salesPaisa"] == 5000
    products = (await client.get("/v1/reports/products?calendar=bs", headers=owner)).json()
    first = nepali_datetime.date(bs.year, bs.month, 1).to_datetime_date()
    assert products["start"] == first.isoformat()

    prefs = (await client.get("/v1/me/preferences", headers=owner)).json()
    assert prefs["calendar"] == "bs"
    r = await client.put("/v1/me/preferences", headers=owner, json={**prefs, "calendar": "ad"})
    assert r.json()["calendar"] == "ad"


async def test_customer_messages_follow_the_senders_language_and_calendar(client, owner):
    prefs = {"language": "ne", "highContrast": False, "voiceAssisted": False, "simplified": False,
             "reducedMotion": False, "textSize": 100, "speechRate": 1.0, "onboardingCompleted": True,
             "calendar": "bs"}
    assert (await client.put("/v1/me/preferences", json=prefs, headers=owner)).status_code == 200
    p = (await client.post("/v1/products", json={"name": "Topi", "pricePaisa": 80000, "stock": "10"},
                           headers=owner)).json()
    inv = (await client.post("/v1/invoices", json={
        "customer": {"name": "Ram Thapa"}, "issue": True, "dueOn": "2027-01-16",
        "lines": [{"productId": p["id"], "quantity": "2"}],
    }, headers=owner)).json()
    text = (await client.post(f"/v1/invoices/{inv['id']}/share", headers=owner)).json()["text"]
    # The invoice gives no pay-by day; a reminder says when it was due.
    assert "तिर्न बाँकी: रु १,६००" in text and "माघ" not in text
    # 16 January 2027 is 2 Magh 2083.
    reminder = (await client.post(f"/v1/customers/{inv['customer']['id']}/reminder", headers=owner)).json()["text"]
    assert reminder.startswith("नमस्ते Ram Thapa,") and "म्याद २ माघ" in reminder
