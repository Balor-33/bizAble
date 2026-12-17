from .test_bills_demo import dealer_and_shop, send
from .test_invoices import worked_example


async def stock_of(client, owner, product):
    return (await client.get(f"/v1/products/{product['id']}", headers=owner)).json()["stock"]


async def today(client, owner):
    return (await client.get("/v1/reports/dashboard", headers=owner)).json()


async def test_return_on_paid_invoice_refunds_and_restocks(client, owner):
    # Rs 990: 2.5 kg rice (Rs 300) + a head massage (Rs 800), less 10%.
    inv, rice, _ = await worked_example(client, owner)
    await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=owner)
    rice_line, massage_line = inv["lines"]
    url = f"/v1/invoices/{inv['id']}/returns"

    r = await client.post(url, json={"lines": [{"lineId": rice_line["id"], "quantity": "1"}]}, headers=owner)
    assert r.status_code == 422 and r.json()["error"]["fields"]["refundMethod"]

    r = await client.post(url, json={"lines": [{"lineId": rice_line["id"], "quantity": "1"}],
                                     "refundMethod": "Cash", "reason": "Too much"}, headers=owner)
    assert r.status_code == 201, r.text
    body = r.json()
    # 1 kg is Rs 120 of the subtotal; less the 10% discount it is Rs 108.
    assert body["returnRecord"]["amountPaisa"] == 10800 and body["returnRecord"]["refundMethod"] == "cash"
    assert body["returnRecord"]["lines"] == [{"lineId": rice_line["id"], "description": "Jeera masino rice",
                                              "quantity": "1", "unit": "kg", "amountPaisa": 12000}]
    assert body["invoice"]["status"] == "paid" and body["invoice"]["returnedPaisa"] == 10800
    assert body["invoice"]["lines"][0]["returnedQuantity"] == "1"
    assert body["invoice"]["returns"][0]["reason"] == "Too much"
    assert "Refunded: Rs 108 by cash" in body["messageText"] and body["customerMessaged"] is True
    assert await stock_of(client, owner, rice) == "23.5"
    assert (await today(client, owner))["today"]["salesPaisa"] == 99000 - 10800
    refund = (await client.get("/v1/transactions?type=sale", headers=owner)).json()["items"][0]
    assert refund["amountPaisa"] == -10800 and refund["category"] == "Return" and refund["source"] == "return"
    # The refund came from an invoice, so it cannot be edited or deleted on its own.
    assert (await client.delete(f"/v1/transactions/{refund['id']}", headers=owner)).status_code == 409

    # The customer hears about it in the messenger.
    msgs = (await client.get("/demo/api/messenger/conversations/+9779812345678")).json()
    assert msgs[-1]["kind"] == "return" and "Returned: 1 kg Jeera masino rice" in msgs[-1]["body"]

    # Only 1.5 kg is left to return.
    r = await client.post(url, json={"lines": [{"lineId": rice_line["id"], "quantity": "2"}],
                                     "refundMethod": "Cash"}, headers=owner)
    assert r.status_code == 422 and "1.5 kg" in r.json()["error"]["message"]

    # The rest comes back by eSewa: it takes exactly what is left, and the invoice is returned.
    r = await client.post(url, json={"lines": [{"lineId": rice_line["id"], "quantity": "1.5"},
                                               {"lineId": massage_line["id"], "quantity": "1"}],
                                     "refundMethod": "eSewa"}, headers=owner)
    assert r.status_code == 201, r.text
    assert r.json()["returnRecord"]["amountPaisa"] == 99000 - 10800
    assert r.json()["invoice"]["status"] == "returned" and r.json()["invoice"]["returnedPaisa"] == 99000
    assert await stock_of(client, owner, rice) == "25"
    assert (await today(client, owner))["today"]["salesPaisa"] == 0
    assert (await today(client, owner))["today"]["saleCount"] == 1
    r = await client.post(url, json={"lines": [{"lineId": rice_line["id"], "quantity": "1"}],
                                     "refundMethod": "Cash"}, headers=owner)
    assert r.status_code == 409


async def test_return_on_unpaid_invoice_lowers_amount_due(client, owner):
    inv, rice, _ = await worked_example(client, owner)
    r = await client.post(f"/v1/invoices/{inv['id']}/returns", json={
        "lines": [{"lineId": inv["lines"][1]["id"], "quantity": "1"}]}, headers=owner)
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["returnRecord"]["amountPaisa"] == 72000 and body["returnRecord"]["refundMethod"] == "none"
    assert body["invoice"]["amountDuePaisa"] == 27000 and body["invoice"]["status"] == "unpaid"
    assert "Amount to pay is now Rs 270" in body["messageText"]
    assert await stock_of(client, owner, rice) == "22.5"   # a service has no stock
    dash = await today(client, owner)
    assert dash["toCollect"] == {"amountPaisa": 27000, "invoiceCount": 1, "overduePaisa": 0, "overdueCustomers": 0}
    assert dash["today"]["salesPaisa"] == 0   # nothing was paid, so nothing to subtract

    # The pay page and the share text ask for the new amount; paying records Rs 270.
    token = inv["payUrl"].rsplit("/", 1)[1]
    page = (await client.get(f"/v1/public/pay/{token}")).json()
    assert page["totalText"] == "Rs 270" and page["returnedPaisa"] == 72000
    share = (await client.post(f"/v1/invoices/{inv['id']}/share", headers=owner)).json()
    assert "Amount to pay: Rs 270" in share["text"]
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", headers=owner)
    assert r.json()["status"] == "paid"
    assert (await today(client, owner))["today"]["salesPaisa"] == 27000


async def test_open_payment_blocks_a_return(client, owner, fake_esewa):
    inv, *_ = await worked_example(client, owner)
    token = inv["payUrl"].rsplit("/", 1)[1]
    assert (await client.post(f"/v1/public/pay/{token}/esewa")).status_code in (200, 201)
    r = await client.post(f"/v1/invoices/{inv['id']}/returns", json={
        "lines": [{"lineId": inv["lines"][0]["id"], "quantity": "1"}]}, headers=owner)
    assert r.status_code == 409 and r.json()["error"]["code"] == "payment_in_progress"


async def test_return_to_dealer_before_and_after_paying(client, owner, dealers):
    ram, shop = await dealer_and_shop(client)
    bill = await send(client, ram, shop)   # 10 kg rice at Rs 120, 5 l oil at Rs 320: Rs 2,800
    lines = (await client.get(f"/v1/bills/{bill['id']}", headers=owner)).json()["lines"]
    r = await client.post(f"/v1/bills/{bill['id']}/accept", json={"lines": [
        {"lineId": lines[0]["id"], "action": "create_product", "name": "Jeera masino rice", "pricePaisa": 15000},
        {"lineId": lines[1]["id"], "action": "create_product", "name": "Mustard oil", "pricePaisa": 35000},
    ]}, headers=owner)
    assert r.status_code == 200, r.text
    products = {p["name"]: p for p in (await client.get("/v1/products", headers=owner)).json()}
    rice, oil = products["Jeera masino rice"], products["Mustard oil"]
    url = f"/v1/bills/{bill['id']}/returns"

    # Before paying: 4 kg of rice goes back and Rs 480 comes off the bill.
    r = await client.post(url, json={"lines": [{"lineId": lines[0]["id"], "quantity": "4"}]}, headers=owner)
    assert r.status_code == 201, r.text
    assert r.json()["invoice"]["amountDuePaisa"] == 280000 - 48000 and r.json()["messageText"] is None
    assert await stock_of(client, owner, rice) == "6"
    assert (await today(client, owner))["toPay"]["amountPaisa"] == 232000
    events = (await client.get(f"/demo/api/dealers/{ram['id']}/bills")).json()
    assert events[0]["returnedText"] == "Rs 480" and events[0]["dueText"] == "Rs 2,320"

    # Paying pays what is left; the expense is Rs 2,320.
    r = await client.post(f"/v1/bills/{bill['id']}/mark-paid", headers=owner)
    assert r.json()["status"] == "paid"
    assert (await today(client, owner))["today"]["expensesPaisa"] == 232000

    # Stock already sold cannot go back to the dealer.
    await client.post(f"/v1/products/{oil['id']}/stock-adjustments",
                      json={"delta": "-4", "reason": "correction"}, headers=owner)
    r = await client.post(url, json={"lines": [{"lineId": lines[1]["id"], "quantity": "2"}],
                                     "refundMethod": "eSewa"}, headers=owner)
    assert r.status_code == 409 and r.json()["error"]["code"] == "insufficient_stock"

    # After paying: 1 l of oil goes back; the dealer refunds Rs 320, so expenses go down.
    r = await client.post(url, json={"lines": [{"lineId": lines[1]["id"], "quantity": "1"}],
                                     "refundMethod": "eSewa"}, headers=owner)
    assert r.status_code == 201, r.text
    assert await stock_of(client, owner, oil) == "0"
    assert (await today(client, owner))["today"]["expensesPaisa"] == 232000 - 32000
    expense = (await client.get("/v1/transactions?type=expense", headers=owner)).json()["items"][0]
    assert expense["amountPaisa"] == -32000 and expense["category"] == "Stock return"
