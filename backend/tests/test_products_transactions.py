
from sqlalchemy import text

from app.db import get_engine

from .conftest import sign_in


async def make_product(client, headers, **kw):
    body = {"name": "Dhaka tote bag", "pricePaisa": 80000, "unit": "pcs", "stock": "3", "lowStockThreshold": "2"}
    body.update(kw)
    r = await client.post("/v1/products", json=body, headers=headers)
    assert r.status_code == 201, r.text
    return r.json()


async def test_product_with_decimal_stock_and_history(client, owner):
    rice = await make_product(client, owner, name="Rice", pricePaisa=12000, unit="kg", stock="10.5",
                              lowStockThreshold="5")
    assert rice["stock"] == "10.5" and rice["isLowStock"] is False
    r = await client.post(f"/v1/products/{rice['id']}/stock-adjustments",
                          json={"delta": "-6", "reason": "damaged", "note": "Wet"}, headers=owner)
    assert r.status_code == 201 and r.json()["stock"] == "4.5" and r.json()["isLowStock"] is True
    history = (await client.get(f"/v1/products/{rice['id']}/stock-adjustments", headers=owner)).json()
    assert [h["reason"] for h in history] == ["damaged", "restock"]
    # Crossing the threshold wrote one low-stock notification.
    notes = (await client.get("/v1/notifications", headers=owner)).json()
    assert [n["type"] for n in notes["items"]] == ["low_stock"] and notes["unreadCount"] == 1


async def test_without_a_selling_price_it_is_cost_plus_a_quarter(client, owner):
    r = await client.post("/v1/products", headers=owner, json={"name": "Thermos", "costPricePaisa": 41000})
    assert r.status_code == 201, r.text
    # रु 410 + 25% = रु 512.50, to the rupee.
    assert r.json()["pricePaisa"] == 51300 and r.json()["costPricePaisa"] == 41000
    # A price said is kept; neither is refused.
    r = await client.post("/v1/products", headers=owner, json={"name": "Cup", "pricePaisa": 9000, "costPricePaisa": 8000})
    assert r.json()["pricePaisa"] == 9000
    r = await client.post("/v1/products", headers=owner, json={"name": "Plate"})
    assert r.status_code == 422


async def test_duplicate_product_name(client, owner):
    await make_product(client, owner)
    r = await client.post("/v1/products", json={"name": "dhaka TOTE bag", "pricePaisa": 1}, headers=owner)
    assert r.status_code == 409 and r.json()["error"]["code"] == "product_exists"


async def test_product_sale_takes_stock_and_refuses_negative(client, owner):
    tote = await make_product(client, owner)
    sale = {"type": "sale", "description": "5 × Dhaka tote bag", "category": "Sale", "amountPaisa": 400000,
            "quantity": "5", "unitPricePaisa": 80000, "paymentMethod": "Cash", "productId": tote["id"]}
    r = await client.post("/v1/transactions", json=sale, headers=owner)
    assert r.status_code == 409
    err = r.json()["error"]
    assert err["code"] == "insufficient_stock" and err["available"] == "3"

    # Nothing is sold beyond stock, even when an older app asks to.
    r = await client.post("/v1/transactions", json={**sale, "allowNegativeStock": True}, headers=owner)
    assert r.status_code == 409

    r = await client.post("/v1/transactions", json={**sale, "quantity": "3", "amountPaisa": 240000}, headers=owner)
    assert r.status_code == 201
    body = r.json()
    assert body["product"]["stock"] == "0" and body["transaction"]["paymentMethod"] == "Cash"
    assert body["transaction"]["unit"] == "pcs"

    # Deleting the sale puts the stock back.
    r = await client.delete(f"/v1/transactions/{body['transaction']['id']}", headers=owner)
    assert r.status_code == 204
    assert (await client.get(f"/v1/products/{tote['id']}", headers=owner)).json()["stock"] == "3"


async def test_transaction_list_paging_and_filters(client, owner):
    for i in range(5):
        r = await client.post("/v1/transactions", json={
            "type": "expense" if i % 2 else "sale", "description": f"Item {i}", "category": "Misc",
            "amountPaisa": 1000 + i, "occurredAt": f"2026-12-1{i}T10:00:00+05:45"}, headers=owner)
        assert r.status_code == 201
    page = (await client.get("/v1/transactions?limit=2", headers=owner)).json()
    assert [t["description"] for t in page["items"]] == ["Item 4", "Item 3"] and page["nextCursor"]
    page2 = (await client.get(f"/v1/transactions?limit=2&cursor={page['nextCursor']}", headers=owner)).json()
    assert [t["description"] for t in page2["items"]] == ["Item 2", "Item 1"]
    sales = (await client.get("/v1/transactions?type=sale", headers=owner)).json()
    assert len(sales["items"]) == 3
    ranged = (await client.get("/v1/transactions?from=2026-12-11&to=2026-12-13", headers=owner)).json()
    assert {t["description"] for t in ranged["items"]} == {"Item 1", "Item 2"}


async def test_idempotency_key_returns_first_response(client, owner):
    body = {"type": "expense", "description": "Rent", "category": "Rent", "amountPaisa": 500000}
    headers = {**owner, "Idempotency-Key": "abc-123"}
    first = await client.post("/v1/transactions", json=body, headers=headers)
    second = await client.post("/v1/transactions", json=body, headers=headers)
    assert first.status_code == second.status_code == 201
    assert first.json() == second.json() and second.headers.get("idempotent-replay") == "true"
    assert len((await client.get("/v1/transactions", headers=owner)).json()["items"]) == 1
    other = await client.post("/v1/transactions", json={**body, "amountPaisa": 1}, headers=headers)
    assert other.status_code == 422 and other.json()["error"]["code"] == "idempotency_key_reused"


async def test_owners_cannot_see_each_other(client, owner):
    tote = await make_product(client, owner)
    other = await sign_in(client, sub="ram", email="ram@example.com", name="Ram")
    await client.post("/v1/business", json={"name": "Ram Store"}, headers=other)
    assert (await client.get(f"/v1/products/{tote['id']}", headers=other)).status_code == 404
    r = await client.post(f"/v1/products/{tote['id']}/stock-adjustments",
                          json={"delta": "5", "reason": "restock"}, headers=other)
    assert r.status_code == 404
    assert (await client.get("/v1/products", headers=other)).json() == []


async def test_validation_error_shape(client, owner):
    r = await client.post("/v1/products", json={"name": "", "pricePaisa": -1, "unit": "sack"}, headers=owner)
    err = r.json()["error"]
    assert r.status_code == 422 and err["code"] == "validation_failed"
    assert {"name", "pricePaisa", "unit"} <= set(err["fields"])


async def test_stock_equals_sum_of_movements(client, owner):
    tote = await make_product(client, owner, stock="10")
    await client.post("/v1/transactions", json={"type": "sale", "description": "x", "category": "Sale",
                                                "amountPaisa": 100, "quantity": "2", "productId": tote["id"]},
                      headers=owner)
    await client.post(f"/v1/products/{tote['id']}/stock-adjustments", json={"delta": "1.5", "reason": "correction"},
                      headers=owner)
    async with get_engine().connect() as conn:
        bad = (await conn.execute(text(
            "SELECT count(*) FROM products p WHERE p.tracks_stock AND p.stock <> "
            "(SELECT coalesce(sum(delta), 0) FROM stock_movements m WHERE m.product_id = p.id)"
        ))).scalar_one()
    assert bad == 0
