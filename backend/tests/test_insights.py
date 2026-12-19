"""Business advice: an AI model writes it from the shop's totals (never customer details), the
figures are worked out by the server, and the rules answer whenever no model can."""

import json

import httpx
import pytest

from app.config import get_settings
from app.services import ai, http, insights

from .test_products_transactions import make_product


async def sell(client, headers, product, quantity, price_paisa, method="Cash"):
    r = await client.post("/v1/transactions", headers=headers, json={
        "type": "sale", "description": f"{quantity} × {product['name']}", "category": "Sale",
        "amountPaisa": quantity * price_paisa, "quantity": str(quantity), "unitPricePaisa": price_paisa,
        "paymentMethod": method, "productId": product["id"]})
    assert r.status_code == 201, r.text


async def spend(client, headers, amount_paisa, category="Rent"):
    r = await client.post("/v1/transactions", headers=headers, json={
        "type": "expense", "description": category, "category": category, "amountPaisa": amount_paisa,
        "paymentMethod": "Cash"})
    assert r.status_code == 201, r.text


@pytest.fixture
async def shop(client, owner):
    shawl = await make_product(client, owner, name="Pashmina shawl", pricePaisa=450000, costPricePaisa=300000,
                               stock="10", lowStockThreshold="3")
    purse = await make_product(client, owner, name="Coin purse", pricePaisa=55000, costPricePaisa=30000,
                               stock="20", lowStockThreshold="5")
    await make_product(client, owner, name="Singing bowl", pricePaisa=250000, costPricePaisa=180000,
                       stock="6", lowStockThreshold="1")
    await sell(client, owner, shawl, 8, 450000, method="eSewa")
    await sell(client, owner, purse, 4, 55000)
    await spend(client, owner, 1000000, "Rent")
    return owner


@pytest.fixture
def model(monkeypatch):
    """A key is set and the model answers, without calling it."""
    monkeypatch.setattr(get_settings(), "ai_api_key", "test-key")
    calls = []

    async def ask_json(system, user, max_tokens=4000):
        calls.append(user)
        return ({
            "summary": "Shawls carry the shop.",
            "health": "good",
            "insights": [
                {"kind": "stock", "priority": 2, "title": "Sell the singing bowls", "detail": "None sold.",
                 "action": "Bundle one with a shawl.", "impact": "रु 10,800 back as cash."},
                {"kind": "growth", "priority": 1, "title": "Restock shawls", "detail": "Only 2 left.",
                 "action": "Order 10 this week.", "impact": "About रु 12,000 more profit a month."},
                {"kind": "nonsense", "priority": 9, "title": "", "detail": "dropped: no title"},
            ],
        }, "qwen/qwen4-35b-a3b")

    monkeypatch.setattr(ai, "ask_json", ask_json)
    return calls


async def test_insights_need_sign_in(client):
    assert (await client.post("/v1/insights", json={})).status_code == 401


async def test_no_sales_yet_says_so_without_asking_the_model(client, owner, model):
    r = await client.post("/v1/insights", headers=owner, json={})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["source"] == "rules" and body["insights"] == [] and body["facts"] == []
    assert "no sales" in body["summary"].lower()
    assert model == []


async def test_without_a_key_the_rules_advise_from_exact_figures(client, shop):
    body = (await client.post("/v1/insights", headers=shop, json={})).json()
    assert body["source"] == "rules" and body["note"] == "off"
    facts = {f["key"]: f for f in body["facts"]}
    # 8 shawls (12,000 profit) and 4 purses (1,000 profit), less 10,000 rent: रु 3,000 of रु 38,200.
    assert facts["keep"]["value"] == "रु 3,000" and facts["keep"]["note"].startswith("8%")
    assert facts["top"]["value"] == "Pashmina shawl" and "रु 12,000" in facts["top"]["note"]
    assert facts["average"]["value"] == "रु 19,100"
    assert facts["low"]["value"] == "Pashmina shawl"
    assert facts["slow"]["value"] == "Singing bowl"
    assert facts["cost"]["value"] == "Rent"
    assert facts["esewa"]["value"] == "94%"
    titles = [i["title"] for i in body["insights"]]
    assert "Pashmina shawl earns you the most" in titles and "Profit is thin" in titles
    assert body["health"] == "watch"


async def test_the_model_writes_the_advice_from_totals_only(client, shop, model):
    # A customer on an invoice: their name and number must not reach the model.
    await client.post("/v1/customers", headers=shop, json={"name": "Hari Gurung", "phone": "+9779841234567"})
    body = (await client.post("/v1/insights", headers=shop, json={"language": "ne",
                                                                 "question": "How can I sell more?"})).json()
    assert body["source"] == "ai" and body["note"] is None and body["model"] == "qwen4-35b-a3b"
    assert body["summary"] == "Shawls carry the shop."
    # Most important first; an item without a title is dropped; unknown kinds become growth.
    assert [i["title"] for i in body["insights"]] == ["Restock shawls", "Sell the singing bowls"]
    # The figures are still the server's own, in Nepali.
    assert {f["key"]: f["label"] for f in body["facts"]}["keep"] == "नाफा"
    prompt = model[0]
    assert "Nepali (Devanagari" in prompt and "How can I sell more?" in prompt
    assert "Hari" not in prompt and "9841234567" not in prompt
    figures = json.loads(prompt.split("The shop's figures:\n", 1)[1])
    assert figures["last_90_days"]["sales"] == 38200 and figures["last_90_days"]["profit"] == 3000
    assert {p["name"] for p in figures["products"]} == {"Pashmina shawl", "Coin purse", "Singing bowl"}

    # Asked again with nothing new: the same advice, without another call.
    again = (await client.post("/v1/insights", headers=shop, json={"language": "ne",
                                                                  "question": "How can I sell more?"})).json()
    assert again["summary"] == body["summary"] and len(model) == 1
    # A new sale changes the figures: asked afresh.
    purse = (await client.get("/v1/products", headers=shop)).json()
    purse = next(p for p in (purse["items"] if isinstance(purse, dict) else purse) if p["name"] == "Coin purse")
    await sell(client, shop, purse, 1, 55000)
    await client.post("/v1/insights", headers=shop, json={"language": "ne", "question": "How can I sell more?"})
    assert len(model) == 2


async def test_when_no_model_answers_the_rules_do(client, shop, monkeypatch):
    monkeypatch.setattr(get_settings(), "ai_api_key", "test-key")

    async def broke(system, user, max_tokens=4000):
        raise ai.AdviceUnavailable("no model answered")

    monkeypatch.setattr(ai, "ask_json", broke)
    body = (await client.post("/v1/insights", headers=shop, json={})).json()
    assert body["source"] == "rules" and body["note"] == "unavailable" and body["insights"]


async def test_a_shops_daily_limit(client, shop, model, monkeypatch):
    monkeypatch.setattr(get_settings(), "insights_daily_requests", 2)
    for _ in range(2):
        assert (await client.post("/v1/insights", headers=shop, json={"refresh": True})).json()["source"] == "ai"
    body = (await client.post("/v1/insights", headers=shop, json={"refresh": True})).json()
    assert body["source"] == "rules" and body["note"] == "limit" and len(model) == 2


async def test_all_shops_together_have_a_daily_limit(client, shop, model, monkeypatch):
    monkeypatch.setattr(get_settings(), "insights_daily_total", 1)
    assert (await client.post("/v1/insights", headers=shop, json={})).json()["source"] == "ai"
    body = (await client.post("/v1/insights", headers=shop, json={"refresh": True})).json()
    assert body["note"] == "limit" and len(model) == 1


async def test_a_busy_model_passes_to_the_next(monkeypatch):
    """The real client against a fake provider: the first model is busy, the second answers in
    ``` fences with the rupee sign written in an Arabic letter."""
    monkeypatch.setattr(get_settings(), "ai_api_key", "test-key")
    monkeypatch.setattr(get_settings(), "ai_models", "first/busy, second/ok:free")
    asked = []

    def provider(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        asked.append(body["model"])
        assert request.headers["Authorization"] == "Bearer test-key"
        assert body["chat_template_kwargs"] == {"enable_thinking": False}
        if body["model"] == "first/busy":
            return httpx.Response(429, json={"error": {"message": "rate-limited upstream"}})
        text = '```json\n{"summary": "रु 500 more", "insights": [{"title": "Order shawls", "impact": "رु 9,000"}]}\n```'
        return httpx.Response(200, json={"choices": [{"message": {"content": text}}]})

    monkeypatch.setattr(http, "transport", httpx.MockTransport(provider))
    answer, used = await ai.ask_json("system", "user")
    assert asked == ["first/busy", "second/ok:free"] and used == "second/ok:free"
    assert ai.short_name(used) == "ok"
    cleaned = insights._clean(answer)
    assert cleaned["insights"][0]["impact"] == "रु 9,000" and cleaned["insights"][0]["kind"] == "growth"


async def test_a_refused_key_stops_at_once(monkeypatch):
    monkeypatch.setattr(get_settings(), "ai_api_key", "bad")
    monkeypatch.setattr(get_settings(), "ai_models", "a/one,b/two")
    asked = []
    monkeypatch.setattr(http, "transport", httpx.MockTransport(
        lambda r: (asked.append(1), httpx.Response(401, json={"error": "unauthorized"}))[1]))
    with pytest.raises(ai.AdviceUnavailable):
        await ai.ask_json("system", "user")
    assert len(asked) == 1


def test_rupees_in_nepali_grouping():
    assert insights.rs(123456789) == "रु 12,34,568"
    assert insights.rs(-50000) == "रु -500"


def test_an_empty_model_list_means_the_default(monkeypatch):
    # An env file with "AI_MODELS=" left empty must not switch the AI off.
    from app.services import ai

    monkeypatch.setattr(get_settings(), "ai_models", "")
    assert ai.models() == [ai.DEFAULT_MODELS]
    monkeypatch.setattr(get_settings(), "ai_models", " , ")
    assert ai.models() == [ai.DEFAULT_MODELS]
