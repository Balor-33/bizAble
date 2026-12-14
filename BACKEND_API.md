# BizAble backend API — proposed

This is the API the mobile app needs before it can stop using sample data.
Today every screen reads from `DemoBusinessRepository`, which holds
everything in memory (`mobile/lib/data/`). The next step is an
`ApiBusinessRepository` that implements the same `BusinessRepository`
interface on top of the endpoints below. After that the screens should not
need to change.

Each endpoint below names the screen that needs it.

## Conventions

| Topic | Rule |
| --- | --- |
| Base URL | `https://api.<domain>/v1` |
| Format | JSON, UTF-8. Field names in `camelCase`. |
| Auth | `Authorization: Bearer <accessToken>` on every route except `/auth/*` |
| Money | Integers in **paisa** (1 रु = 100 paisa), so amounts never use floats. The app formats them as `रु 1,24,600`. Every money field ends in `…Paisa`. |
| Dates | ISO-8601 with an offset (`2026-12-14T10:42:00+05:45`). Reports group days by the business's `timezone` (default `Asia/Kathmandu`). |
| IDs | Opaque strings (ULID/UUID). The client never builds IDs itself. |
| Language | `Accept-Language: en` or `ne`. It applies to generated text and error messages. |
| Paging | Cursor paging: `?limit=50&cursor=…` → `{ "items": [...], "nextCursor": "…" \| null }` |
| Writes | `POST` routes that create records accept an `Idempotency-Key` header. A retry on a bad connection then cannot record a sale twice. |
| Errors | `{ "error": { "code": "validation_failed", "message": "Readable sentence", "fields": { "amount": "Must be above zero" } } }`. The app reads `message` aloud when Voice Assisted is on, so write it as a full sentence. |
| Versioning | `/v1` in the path. Changes within v1 only add fields. |

## 1. Authentication

The app's onboarding offers **Continue with Google** and **Continue as guest**.

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/auth/google` | Exchange a Google ID token for BizAble tokens. Body: `{ "idToken": "…" }` |
| `POST` | `/auth/guest` | Create an anonymous account with sample data, so guest mode can save records too. Body: `{ "deviceId": "…" }` |
| `POST` | `/auth/guest/upgrade` | Attach Google to a guest account and keep its data. Body: `{ "idToken": "…" }` |
| `POST` | `/auth/refresh` | `{ "refreshToken": "…" }` → new token pair |
| `POST` | `/auth/logout` | Revoke the refresh token |
| `DELETE` | `/me` | Delete the account and all its data |

Response for the first three:

```json
{
  "accessToken": "…", "refreshToken": "…", "expiresIn": 3600,
  "user": { "id": "usr_…", "name": "Sarita Adhikari", "email": "…", "isGuest": false },
  "isNewUser": true
}
```

## 2. Business profile — Home header, Profile

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/business` | The signed-in user's business |
| `POST` | `/business` | Create one after sign-up |
| `PATCH` | `/business` | Edit name, owner name, location, currency or time zone |

```json
{
  "id": "biz_…",
  "name": "Sarita Handicrafts",
  "ownerName": "Sarita Adhikari",
  "location": "Pokhara, Nepal",
  "currency": "NPR",
  "timezone": "Asia/Kathmandu",
  "isSample": true
}
```

## 3. Preferences — Onboarding, Accessibility, Profile → Language

The app currently loses these settings on restart. Storing them on the
server keeps them across restarts and devices.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/me/preferences` | Read |
| `PUT` | `/me/preferences` | Replace all; returns the saved object |

```json
{
  "language": "en",            // "en" | "ne"
  "highContrast": false,
  "voiceAssisted": true,
  "simplified": false,
  "reducedMotion": false,
  "textSize": 120,             // 100–150, steps of 10
  "speechRate": 1.0,           // 0.75 | 1.0 | 1.25
  "onboardingCompleted": true
}
```

## 4. Transactions — Transactions, Home "Recent transactions", Assistant confirm

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/transactions` | List, newest first. Filters: `type=sale\|expense`, `from`, `to`, `q` (searches description and category), `productId`, plus paging |
| `POST` | `/transactions` | Record a sale or expense |
| `GET` | `/transactions/{id}` | One record |
| `PATCH` | `/transactions/{id}` | Correct a record |
| `DELETE` | `/transactions/{id}` | Remove a record; restores product stock for a product sale |

```json
{
  "id": "txn_…",
  "type": "sale",                       // "sale" | "expense"
  "description": "5 × Dhaka tote bag",
  "category": "Sale",                   // expenses: "Supplies", "Packaging", "Rent", …
  "amountPaisa": 400000,
  "occurredAt": "2026-12-14T10:42:00+05:45",
  "quantity": 5,                        // optional
  "unit": "item",                       // optional
  "unitPricePaisa": 80000,              // optional
  "paymentMethod": "Cash",              // optional: "Cash" | "eSewa" | "Khalti" | "Bank" | "Credit"
  "productId": "prd_…",                 // optional, for product sales
  "source": "assistant_voice",          // "manual" | "assistant_text" | "assistant_voice"
  "createdAt": "…"
}
```

**Rules for `POST /transactions` with a `productId` and `type: "sale"`**

- The server takes `quantity` out of that product's stock **in the same
  database transaction**.
- If stock would go below zero, respond `409 insufficient_stock` with
  `{ "available": 3 }`. The client then asks the person to confirm, and
  retries with `"allowNegativeStock": true` (or records 3 and restocks).
- The response includes the updated product, so the client does not need
  a second request:
  `{ "transaction": {…}, "product": {…} }`.

## 5. Reports — Home, Transactions summary card, Insights

The client works these numbers out itself today (`BusinessMetrics`). That
does not scale past a few hundred records and is not safe across time
zones, so the server should calculate them.

| Method | Path | Feeds |
| --- | --- | --- |
| `GET` | `/reports/dashboard` | Home: today's sales and count, month-to-date revenue and its change, this month's expenses, estimated month profit, 6-month profit bars |
| `GET` | `/reports/weekly?end=2026-12-14` | Transactions: 7 daily sales and expense pairs, week net, and its change against the previous 7 days |
| `GET` | `/reports/monthly?months=6` | Insights chart: revenue and expenses per month; the current month is marked `estimated` |
| `GET` | `/reports/insights?period=month` | Insights: headline, explanation, top products and their share, suggestions |

`GET /reports/dashboard`

```json
{
  "today": { "salesPaisa": 980000, "expensesPaisa": 125000, "saleCount": 3 },
  "monthToDate": { "salesPaisa": 6420000, "expensesPaisa": 1710000, "changeVsLastMonthPct": 8.2 },
  "estimatedMonthProfitPaisa": 4825000,
  "profitChangePct": 12.4,
  "profitByMonth": [
    { "month": "2026-07", "profitPaisa": 3100000, "estimated": false },
    { "month": "2026-12", "profitPaisa": 4825000, "estimated": true }
  ]
}
```

`GET /reports/insights` returns text the app shows and reads aloud as it
is, so it must be in the requested language:

```json
{
  "period": { "from": "2026-12-01", "to": "2026-12-14" },
  "headline": "Your profit is growing steadily",
  "explanation": "You earned 12.4% more profit than at this point last month, mostly from Dhaka tote bag sales.",
  "metrics": {
    "revenue":  { "valuePaisa": 12460000, "changePct": 8.2 },
    "expenses": { "valuePaisa": 3210000,  "changePct": -2.1 },
    "profit":   { "valuePaisa": 4825000,  "changePct": 12.4 }
  },
  "chartDescription": "Revenue rose from 62 thousand in July to an estimated 125 thousand in December. Expenses stayed between 25 and 36 thousand.",
  "highlights": [
    { "title": "Dhaka tote bags lead sales", "body": "They generated 38% of this month's revenue. Only 3 left, so consider restocking soon." }
  ]
}
```

The numbers should come from SQL. Only the `headline`, `explanation` and
`highlights` wording should come from the language model, and only from
those numbers, so it cannot make up figures.

## 6. Products and inventory — Inventory, Home alert, Marketing product picker

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/products` | List. Filters: `q`, `lowStock=true` |
| `POST` | `/products` | Add a product |
| `GET` | `/products/{id}` | One product |
| `PATCH` | `/products/{id}` | Edit name, price, low-stock threshold or image |
| `DELETE` | `/products/{id}` | Archive it (past sales keep their link to it) |
| `POST` | `/products/{id}/stock-adjustments` | Restock or correct stock: `{ "delta": 20, "reason": "restock" \| "correction" \| "damaged", "note": "…" }`. Keeps a history instead of overwriting the count |
| `GET` | `/products/{id}/stock-adjustments` | That history |
| `POST` | `/products/{id}/image` | `multipart/form-data` upload; returns `imageUrl` |

```json
{
  "id": "prd_…",
  "name": "Dhaka tote bag",
  "pricePaisa": 80000,
  "stock": 3,
  "lowStockThreshold": 5,
  "isLowStock": true,
  "imageUrl": null,
  "archived": false
}
```

The app's `ProductVisual` placeholder tint only stands in until products
have real images. The server does not need to store it.

## 7. AI assistant — Assistant

The assistant turns what someone says or types into a **draft**. Nothing is
saved until the person presses Confirm, which calls `POST /transactions`
with the draft (and `source`).

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/assistant/interpret` | Text → reply and/or draft |
| `POST` | `/assistant/transcribe` | Audio → text (speech-to-text) |
| `POST` | `/assistant/voice` | Audio → transcript, reply and/or draft in one call. Saves a round trip on slow networks |
| `GET` | `/assistant/conversations/{id}` | Restore a chat after the app restarts (optional) |

`POST /assistant/interpret`

```json
// request
{ "text": "Aaja 5 ota jhola 800 rupaiya ko dar le beche.", "conversationId": "cnv_…", "language": "ne" }

// response
{
  "conversationId": "cnv_…",
  "intent": "record_sale",       // "record_sale" | "record_expense" | "query_summary" | "query_stock" | "help" | "unknown"
  "reply": "Please check this sale: 5 Dhaka tote bags at 800 rupees each, for a total of 4,000 rupees.",
  "draft": {
    "type": "sale",
    "description": "5 × Dhaka tote bag",
    "category": "Sale",
    "amountPaisa": 400000,
    "quantity": 5,
    "unitPricePaisa": 80000,
    "productId": "prd_…",
    "paymentMethod": "Cash"
  },
  "confidence": 0.93,
  "warnings": [ { "code": "insufficient_stock", "message": "You only have 3 Dhaka tote bags in stock." } ]
}
```

- It must handle romanized Nepali (`jhola`, `ota`, `rupaiya`), Devanagari and
  English, including mixed sentences.
- It must match spoken product names to the business's own products. The
  server gives the model the product list.
- Questions ("today's summary", "check stock") return a `reply` with no
  `draft`. The answer comes from the same data as `/reports` and `/products`.
- `/assistant/transcribe` and `/assistant/voice` take
  `multipart/form-data` with `audio` (m4a/AAC or webm/opus, at most 60 s)
  and `language`. They respond with
  `{ "transcript": "…", "language": "ne" }` plus the interpret fields.
- The app needs microphone permission, and Android needs `RECORD_AUDIO`.
  The current voice panel is a demo that uses a sample transcript and does
  not touch the microphone.

## 8. AI marketing — AI Marketing

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/marketing/generate` | Make a caption, product description or promo message |
| `GET` | `/marketing/drafts` | Saved posts (optional) |
| `POST` | `/marketing/drafts` | Save an edited post (optional) |

```json
// request
{ "productId": "prd_…", "contentType": "caption", "language": "both", "tone": "warm" }
// contentType: "caption" | "description" | "promo";  language: "en" | "ne" | "both"

// response
{
  "id": "gen_…",
  "text": "Carry a piece of Nepal wherever you go…",
  "textNe": "जहाँ गए पनि नेपालको एउटा टुक्रा…",   // present for "ne" and "both"
  "hashtags": ["#MadeInNepal", "#DhakaCraft", "#SupportLocal"]
}
```

Until this exists, `CaptionGenerator` in the app fills templates.

## 9. Notifications — Home bell

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/notifications` | Low stock, weekly summary ready, and so on. Includes `unreadCount` for the bell dot |
| `POST` | `/notifications/{id}/read` | Mark one as read |
| `POST` | `/notifications/read-all` | Mark all as read |
| `POST` | `/devices` | Register an FCM/APNs push token: `{ "token": "…", "platform": "android" }` |
| `DELETE` | `/devices/{token}` | Unregister on logout |

Low-stock notifications should fire when a sale moves stock **across** the
threshold, not on every sale after that.

## 10. Sync and offline (phase 2)

Small shops often lose signal. The app should be able to queue sales
offline:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/sync?since=<cursor>` | Records changed since the cursor, including deletions, for transactions and products |
| `POST` | `/sync/batch` | Up to 100 queued creates, each with its own `Idempotency-Key`; returns the result for each one |

## 11. Export (phase 2)

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/exports/transactions.csv?from=&to=` | CSV for an accountant or a loan application |

## What the app has to change when this lands

1. Add an `http` client and an `ApiBusinessRepository`. Make the repository
   methods `Future`-based, and show loading and error states in the
   screens (they currently read synchronously).
2. Android: add `<uses-permission android:name="android.permission.INTERNET"/>`
   to the main `AndroidManifest.xml`. Today it only appears in the debug and
   profile manifests.
3. Store tokens in secure storage (Keychain / Keystore).
4. Load and save preferences through `/me/preferences` at startup and on
   change.
5. Replace `ProductAwareInterpreter` with `/assistant/interpret`, and
   `CaptionGenerator` with `/marketing/generate`.
6. Keep the on-device read-aloud channel (`bizable/speech`). Text-to-speech
   stays on the device, so the backend does not need a TTS endpoint.

## Suggested build order

1. Auth (guest + Google), business, preferences
2. Products + transactions with the stock rule
3. Reports (dashboard, weekly, monthly)
4. Assistant interpret (text), then voice
5. Insights wording, marketing generation
6. Notifications and push
7. Sync/offline, export
