from .conftest import sign_in


async def test_google_sign_in_and_refresh_rotation(client):
    r = await client.post("/v1/auth/google", json={"idToken": "google:abc:a@example.com:Asha"})
    body = r.json()
    assert r.status_code == 200 and body["isNewUser"] is True and body["user"]["isGuest"] is False
    again = await client.post("/v1/auth/google", json={"idToken": "google:abc:a@example.com:Asha"})
    assert again.json()["isNewUser"] is False

    first = body["refreshToken"]
    r = await client.post("/v1/auth/refresh", json={"refreshToken": first})
    assert r.status_code == 200
    second = r.json()["refreshToken"]
    # Reusing the old token ends every session, including the new one.
    assert (await client.post("/v1/auth/refresh", json={"refreshToken": first})).status_code == 401
    assert (await client.post("/v1/auth/refresh", json={"refreshToken": second})).status_code == 401


async def test_bad_google_token(client):
    r = await client.post("/v1/auth/google", json={"idToken": "not-a-google-token"})
    assert r.status_code == 401 and r.json()["error"]["code"] == "invalid_google_token"


async def test_protected_routes_need_a_token(client):
    r = await client.get("/v1/business")
    assert r.status_code == 401 and r.json()["error"]["message"]


async def test_guest_sets_up_own_shop_and_must_upgrade_for_invoices(client):
    r = await client.post("/v1/auth/guest", json={"deviceId": "device-123456"})
    assert r.status_code == 200
    headers = {"Authorization": f"Bearer {r.json()['accessToken']}"}
    # No sample shop: the guest sets up their own, which starts empty.
    r = await client.get("/v1/business", headers=headers)
    assert r.status_code == 404 and r.json()["error"]["code"] == "business_required"
    r = await client.post("/v1/business", json={"name": "Gita Store", "ownerName": "Gita", "location": "Pokhara"},
                          headers=headers)
    assert r.status_code == 201, r.text
    business = r.json()
    assert business["isSample"] is False
    assert (await client.get("/v1/products", headers=headers)).json() == []

    r = await client.get("/v1/invoices", headers=headers)
    assert r.status_code == 403 and r.json()["error"]["code"] == "google_required"

    r = await client.post("/v1/auth/guest/upgrade", json={"idToken": "google:g1:g@example.com:Gita"}, headers=headers)
    assert r.status_code == 200 and r.json()["user"]["isGuest"] is False
    headers = {"Authorization": f"Bearer {r.json()['accessToken']}"}
    assert (await client.get("/v1/invoices", headers=headers)).status_code == 200
    # The guest's data stayed.
    assert (await client.get("/v1/business", headers=headers)).json()["id"] == business["id"]


async def test_preferences_round_trip(client, owner):
    prefs = {"language": "ne", "highContrast": True, "voiceAssisted": True, "simplified": False,
             "reducedMotion": True, "textSize": 130, "speechRate": 1.25, "onboardingCompleted": True, "calendar": "ad",
             "onlineVoice": False}
    r = await client.put("/v1/me/preferences", json=prefs, headers=owner)
    assert r.status_code == 200 and r.json() == prefs
    assert (await client.get("/v1/me/preferences", headers=owner)).json() == prefs


async def test_delete_me_removes_business(client, owner):
    assert (await client.delete("/v1/me", headers=owner)).status_code == 204
    headers = await sign_in(client)
    assert (await client.get("/v1/business", headers=headers)).status_code == 404


async def test_delete_me_with_paid_invoice(client, owner):
    from .test_invoices import worked_example

    inv, *_ = await worked_example(client, owner)
    r = await client.post(f"/v1/invoices/{inv['id']}/mark-paid", json={"method": "cash"}, headers=owner)
    assert r.status_code == 200
    assert (await client.delete("/v1/me", headers=owner)).status_code == 204
