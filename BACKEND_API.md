# BizAble backend API — proposed

This is the API the mobile app needs before it can stop using sample data.
Today every screen reads from `DemoBusinessRepository`, which holds
everything in memory (`mobile/lib/data/`). The next step is an
`ApiBusinessRepository` that implements the same `BusinessRepository`
interface on top of the endpoints below. After that the screens should not
need to change.

Each endpoint below names the screen that needs it.

The backend is **FastAPI with PostgreSQL**. The same service also serves
the public pay page (section 12) and the demo web app (section 16), which
plays a dealer sending bills and a customer receiving invoices.

## Conventions

| Topic | Rule |
| --- | --- |
| Base URL | `https://api.<domain>/v1` |
| Format | JSON, UTF-8. Field names in `camelCase`. |
| Auth | `Authorization: Bearer <accessToken>` on every route except `/auth/*`, `/public/*`, `/payments/esewa/*` and `/demo/*` |
| Money | Integers in **paisa** (1 रु = 100 paisa), so amounts never use floats. The app formats them as `रु 1,24,600`. Every money field ends in `…Paisa`. |
| Quantities | Decimal **strings** with up to 3 places (`"2.5"`), stored as `NUMERIC(12,3)`, so 1.5 kg stays exact. They go with a `unit` from this list: `pcs`, `dozen`, `packet`, `kg`, `g`, `l`, `ml`, `m`, `hour`, `session`, `job`. |
| Phone numbers | E.164 (`+9779812345678`). The app accepts `98…` and adds `+977`. |
| Dates | ISO-8601 with an offset (`2026-12-14T10:42:00+05:45`). Reports group days by the business's `timezone` (default `Asia/Kathmandu`). |
| IDs | Opaque strings (ULID/UUID). The client never builds IDs itself. |
| Language | `Accept-Language: en` or `ne`. It applies to generated text and error messages. |
| Paging | Cursor paging: `?limit=50&cursor=…` → `{ "items": [...], "nextCursor": "…" \| null }` |
| Writes | `POST` routes that create records accept an `Idempotency-Key` header. A retry on a bad connection then cannot record a sale twice. |
| Errors | `{ "error": { "code": "validation_failed", "message": "Readable sentence", "fields": { "amount": "Must be above zero" } } }`. The app reads `message` aloud when Voice Assisted is on, so write it as a full sentence. A bug on the server answers `500` with code `server_error` and a `requestId` to quote. Too many requests: `429 rate_limited`. |
| Versioning | `/v1` in the path. Changes within v1 only add fields. |

## 1. Authentication

Sign-in is with **Google**. The app's onboarding also offers **Continue as
guest**. A guest sets up their own shop, as a Google user does (`POST
/business`); there is no sample data. Invoices, bills and
payments need a Google account: payments and push alerts must reach a
known owner and device. A guest who tries them is asked to upgrade with
`/auth/guest/upgrade`.

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/auth/google` | Exchange a Google ID token for BizAble tokens. Body: `{ "idToken": "…" }` |
| `POST` | `/auth/guest` | Create an anonymous account, so guest mode can save records too. `GET /business` then answers `404 business_required` until the guest creates one. Body: `{ "deviceId": "…" }` |
| `POST` | `/auth/guest/upgrade` | Attach Google to a guest account and keep its data. Body: `{ "idToken": "…" }` |
| `POST` | `/auth/refresh` | `{ "refreshToken": "…" }` → new token pair |
| `POST` | `/auth/logout` | Revoke the refresh token |
| `GET` | `/me` | The signed-in user |
| `DELETE` | `/me` | Delete the account and all its data |
| `POST` | `/auth/dev` | Local development only (`ALLOW_DEV_LOGIN=true`): sign in with `{ "email": "…", "name": "…" }` and no Google. Hidden and refused everywhere else |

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

## 4. Sales and purchases — "Sales & Purchases" tab, Home, Assistant confirm

The app calls these records **sales** and **purchases or expenses**. The API
keeps the names `sale` and `expense`; an expense that names a product is a
**purchase** of stock.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/transactions` | List, newest first. Filters: `type=sale\|expense`, `from`, `to`, `q` (searches description and category), `productId`, plus paging |
| `POST` | `/transactions` | Record a sale or expense |
| `GET` | `/transactions/{id}` | One record |
| `PATCH` | `/transactions/{id}` | Correct a record |
| `DELETE` | `/transactions/{id}` | Remove a record and undo its stock movement. A purchase whose stock has since been sold cannot be removed (`409 insufficient_stock`) |

```json
{
  "id": "txn_…",
  "type": "sale",                       // "sale" | "expense"
  "description": "5 × Dhaka tote bag",
  "category": "Sale",                   // expenses: "Supplies", "Packaging", "Rent", …
  "amountPaisa": 400000,
  "occurredAt": "2026-12-14T10:42:00+05:45",
  "quantity": "5",                      // optional, decimal string
  "unit": "pcs",                        // optional
  "unitPricePaisa": 80000,              // optional
  "paymentMethod": "Cash",              // optional: "Cash" | "eSewa" | "Khalti" | "Bank"
  "productId": "prd_…",                 // optional, for product sales
  "invoiceId": null,                    // set when the payment of an invoice or bill made this record
  "source": "assistant_voice",          // "manual" | "assistant_text" | "assistant_voice" | "invoice" | "bill" | "return" | "import"
  "createdAt": "…"
}
```

Selling on credit is no longer a payment method. It is an unpaid invoice
(section 10), which shows up under "To collect" until it is paid.
Records that came from an invoice or bill (`invoiceId` set) cannot be
edited or deleted here: cancel the invoice instead.

**Rules for `POST /transactions` with a `productId` and `type: "sale"`**

- The server takes `quantity` out of that product's stock **in the same
  database transaction**.
- If stock would go below zero, respond `409 insufficient_stock` with
  `{ "available": 3 }`. The client then asks the person to confirm, and
  retries with `"allowNegativeStock": true` (or records 3 and restocks).
- The response includes the updated product, with its sales figures and
  suggestions, so the client does not need a second request:
  `{ "transaction": {…}, "product": {…} }`.
- The app does not offer the retry: it never lets the owner sell more than
  is in stock, in the form or in the assistant.

**Rules for `POST /transactions` with a `productId` and `type: "expense"` (a purchase)**

- `quantity` is required. The server **adds** it to stock (movement reason
  `purchase`) and sets the product's cost price to `unitPricePaisa`, or to
  `amountPaisa / quantity` when no unit price is sent.

**Profit fields on every record**

- `costPaisa` (sales): what the goods sold cost the shop, taken from the product's cost price
  when the sale was made. `0` for a service, `null` when the product had no cost price yet.
  A payment on an invoice carries its share of the invoice's cost; a refund a minus cost.
- `stockPaisa` (expenses): the part of the expense that bought stock. All of a purchase; on a
  dealer bill, the share of the bill whose lines went into stock.
- Profit = sales − `costPaisa` of the sales − (expenses − `stockPaisa`). Buying stock is not a
  loss on the day; it becomes cost when the goods sell.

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
| `GET` | `/reports/products?from=2026-12-01&to=2026-12-17` | Profit per product: quantity sold, revenue, cost, profit and margin, most profit first. Default: this month so far |

Profit everywhere is real profit: sales less what the goods sold cost less the expenses that
did not buy stock (see section 4). `today` and `monthToDate` add `costOfSalesPaisa`,
`stockBoughtPaisa`, `profitPaisa` and `uncostedSalesPaisa` (sales of products with no cost
price; the profit is too high by their cost, so the app asks for cost prices). Weekly days and
monthly months add `profitPaisa`.

`GET /reports/dashboard`

```json
{
  "today": { "salesPaisa": 980000, "expensesPaisa": 125000, "saleCount": 3 },
  "monthToDate": { "salesPaisa": 6420000, "expensesPaisa": 1710000, "changeVsLastMonthPct": 8.2 },
  "estimatedMonthProfitPaisa": 4825000,
  "profitChangePct": 12.4,
  "toCollect": { "amountPaisa": 254000, "invoiceCount": 3 },   // unpaid sales invoices
  "toPay":     { "amountPaisa": 1240000, "billCount": 1 },     // accepted, unpaid bills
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

## 6. Products and inventory — Inventory, Home alert

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/products` | List. Filters: `q`, `lowStock=true` |
| `POST` | `/products` | Add a product |
| `GET` | `/products/{id}` | One product |
| `PATCH` | `/products/{id}` | Edit name, selling price, cost price (`null` clears it), low-stock threshold or image |
| `DELETE` | `/products/{id}` | Archive it (past sales keep their link to it) |
| `POST` | `/products/{id}/stock-adjustments` | The restock form: `{ "delta": "20", "reason": "restock" \| "correction" \| "damaged", "note": "…" }`. Keeps a history instead of overwriting the count |
| `GET` | `/products/{id}/stock-adjustments` | That history. It also lists the movements made by invoices (`invoice_issued`, `invoice_cancelled`), accepted bills (`bill_accepted`) and quick sales (`sale`), each with a link to its record |
| `POST` | `/products/{id}/image` | `multipart/form-data` upload; returns `imageUrl` |

Stock changes only through forms that leave a history: the restock form
above, issuing or cancelling an invoice, accepting a bill, recording a
product sale or purchase, and a CSV import. The count is never typed over.

Accepting a dealer's bill sets each product's cost price to what the bill
charged per unit, after the bill's discount.

```json
{
  "id": "prd_…",
  "name": "Dhaka tote bag",
  "pricePaisa": 80000,              // selling price per unit
  "costPricePaisa": 52000,          // what the shop pays per unit; null when unknown
  "unit": "pcs",
  "tracksStock": true,              // false for services, such as a massage hour
  "stock": "3",                     // decimal string; null when tracksStock is false
  "lowStockThreshold": "5",
  "isLowStock": true,
  "imageUrl": null,
  "archived": false,
  "soldLast30Days": "14",           // net of returns and cancellations
  "usualQuantities": ["1", "2"],    // the most common amounts in one sale, last 90 days
  "suggestedOrder": "20",           // about two weeks of sales plus the low-stock line,
                                    // less stock and open orders; null when not needed yet
  "onOrder": "20"                   // ordered from dealers and not billed yet; null if none
}
```

### Orders to dealers — the low-stock "Order" button

Google accounts only (`403 google_required` for guests; the app lets a
guest share the order as a message instead).

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/dealers` | Who the shop can order from: suppliers it has had bills from and, in demo mode, the demo dealers. Each has `productIds` it supplied before, to pick the right one, and `owedPaisa` and `openBills`: what the shop still owes them on accepted bills |
| `POST` | `/orders` | `{ "dealerId", "productId" \| "description", "quantity", "unit"?, "note"? }`. A demo dealer sees it in the dealer portal and can turn it into a bill |
| `GET` | `/orders?status=sent\|billed\|cancelled` | The shop's orders |
| `POST` | `/orders/{id}/cancel` | Cancel an order that has not been billed |

An order carries `messageText`, ready to share with a dealer who is not in
the portal. When the dealer bills it, the order becomes `billed` and links
to the bill.

The app's `ProductVisual` placeholder tint only stands in until products
have real images. The server does not need to store it.

## 7. AI assistant — Assistant

**Today** the assistant runs on the phone with rules, not a language model
(`mobile/lib/features/assistant/demo_entry_interpreter.dart`). It records
sales of the shop's own products, only within stock; purchases (which add
stock); and expenses. It answers questions about one product's stock or
price, all stock, low stock, what to order, the best seller, and today's,
this week's or this month's totals. The endpoints below are the plan for a
server-side model later.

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
    "quantity": "5",
    "unit": "pcs",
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
- A sentence with a customer and several items ("Sita, 9812345678, 2.5 kg
  rice at 120, 1 litre oil 250, 10% off") returns intent `create_invoice`
  and an `invoiceDraft` in the request shape of `POST /invoices`. It opens
  the invoice form filled in. Nothing is issued until the owner confirms.
- `/assistant/transcribe` and `/assistant/voice` take
  `multipart/form-data` with `audio` (m4a/AAC or webm/opus, at most 60 s)
  and `language`. They respond with
  `{ "transcript": "…", "language": "ne" }` plus the interpret fields.
- The app needs microphone permission, and Android needs `RECORD_AUDIO`.
  The current voice panel is a demo that uses a sample transcript and does
  not touch the microphone.

## 8. AI marketing — removed for now

The app no longer has a marketing screen. Nothing on the server is needed
until it comes back.

<!-- Earlier proposal, kept for later: -->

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

## 9. Customers — Invoice form customer picker

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/customers?q=` | Search by name or phone, so the picker suggests as the owner types. `?owing=true`: only customers who owe, most owed first |
| `POST` | `/customers` | Add one. An invoice that names a new phone number also adds one |
| `GET` | `/customers/{id}` | One customer, with what they still owe |
| `PATCH` | `/customers/{id}` | Edit name or phone |
| `GET` | `/customers/{id}/statement` | Credit (udharo): `{ customer, balancePaisa, bills: [{ number, status, totalPaisa, returnedPaisa, paidPaisa, amountDuePaisa }], payments: [{ occurredAt, amountPaisa, method, invoiceNumber }] }` |
| `POST` | `/customers/{id}/payments` | `{ "amountPaisa": 40000, "method": "cash" }`: money toward what they owe, not one bill. Pays the oldest unpaid bills first; returns the statement. At most the balance |
| `POST` | `/customers/{id}/reminder` | `{ text, balancePaisa }`: a polite message listing each unpaid bill with its pay link, to share. `409 nothing_owed` |

```json
{ "id": "cus_…", "name": "Sita Gurung", "phone": "+9779812345678", "unpaidPaisa": 99000, "invoiceCount": 4 }
```

A business has one customer per phone number.

## 10. Invoices (sales) — Invoices list, invoice form, Home "To collect"

An invoice is the bill an owner gives a customer.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/invoices` | List, newest first. Filters: `status`, `customerId`, `from`, `to`, `q`, plus paging |
| `POST` | `/invoices` | Create a draft, or create and issue in one call with `"issue": true` |
| `GET` | `/invoices/{id}` | One invoice |
| `PATCH` | `/invoices/{id}` | Edit a draft. Issued invoices cannot change |
| `DELETE` | `/invoices/{id}` | Delete a draft |
| `POST` | `/invoices/{id}/issue` | Draft → unpaid. Gives it a number, takes stock out, makes the pay link |
| `POST` | `/invoices/{id}/mark-paid` | The customer paid in cash: `{ "method": "cash" }` for all that is owed, or `{ "amountPaisa": 10000 }` for a part. Takes an `Idempotency-Key` |
| `POST` | `/invoices/{id}/cancel` | Unpaid → cancelled. Puts the stock back |
| `POST` | `/invoices/{id}/returns` | The customer brought goods back. See [Returns](#returns) |
| `POST` | `/invoices/{id}/share` | Message text, pay link and QR for sharing. `{ "channel": "native" \| "demo_messenger" }` |
| `GET` | `/invoices/{id}/qr.png` | QR image of the pay link, for the share sheet |

**Cash sale:** `"cashSale": true` issues the invoice and marks it paid in
cash in one call. It needs no customer: without one it is billed to
"Cash customer".

Request:

```json
{
  "customer": { "name": "Sita Gurung", "phone": "+9779812345678" },   // or "customerId"
  "lines": [
    { "productId": "prd_…", "description": "Jeera masino rice", "quantity": "2.5", "unit": "kg", "ratePaisa": 12000 },
    { "productId": null, "description": "Head massage", "quantity": "1", "unit": "hour", "ratePaisa": 80000 }
  ],
  "discount": { "type": "percent", "value": "10" },   // or { "type": "amount", "valuePaisa": 5000 }, or null
  "note": null,
  "issue": true
}
```

Response:

```json
{
  "id": "inv_…",
  "number": "INV-0042",
  "status": "unpaid",              // "draft" | "unpaid" | "paid" | "cancelled"
  "customer": { "id": "cus_…", "name": "Sita Gurung", "phone": "+9779812345678" },
  "lines": [
    { "id": "lin_…", "productId": "prd_…", "description": "Jeera masino rice", "quantity": "2.5", "unit": "kg", "ratePaisa": 12000, "lineTotalPaisa": 30000 },
    { "id": "lin_…", "productId": null, "description": "Head massage", "quantity": "1", "unit": "hour", "ratePaisa": 80000, "lineTotalPaisa": 80000 }
  ],
  "subtotalPaisa": 110000,
  "discount": { "type": "percent", "value": "10" },
  "discountPaisa": 11000,
  "totalPaisa": 99000,
  "issuedAt": "2026-12-15T11:05:00+05:45",
  "paidAt": null,
  "paymentMethod": null,           // "cash" | "esewa" once paid
  "payUrl": "https://<domain>/pay/9fK2…"
}
```

**Rules**

- The server does every sum. Line total = quantity × rate, rounded half up
  to whole paisa. Subtotal = sum of line totals. A percent discount is 0 to
  100 with up to 2 decimals and is rounded the same way. An amount discount
  cannot be more than the subtotal. Total = subtotal − discount. The form
  shows its own sums as a preview only.
- An invoice needs at least one line, with quantity above zero and a rate
  of zero or more. A line linked to a product uses that product's unit.
- **Issuing** gives the invoice the business's next number (never reused),
  takes each stocked product's quantity out of stock, and creates the pay
  link, all in one database transaction. Stock below zero gets the same
  `409 insufficient_stock` answer as `POST /transactions`.
- **Money counts when paid.** Payment (cash or eSewa) creates one `sale`
  transaction for the total, with `invoiceId` set. Until then the invoice
  counts under "To collect".
- An issued invoice cannot be edited: cancel it and issue a new one.
  A paid invoice cannot be cancelled; refunds are outside the pilot.
- No partial payments: an invoice is either unpaid or paid in full.

`POST /invoices/{id}/share` response:

```json
{
  "text": "Sarita Handicrafts — Bill INV-0042\nFor: Sita Gurung (9812345678)\nAmount to pay: Rs 990\nPay with eSewa: https://<domain>/pay/9fK2…",
  "payUrl": "https://<domain>/pay/9fK2…",
  "qrPngUrl": "https://api.<domain>/v1/invoices/inv_…/qr.png"
}
```

`native` returns the text for Android's share sheet (WhatsApp, SMS and so
on). `demo_messenger` also posts it to the demo messenger (section 16).

## 11. Bills (purchases) — Bills inbox, Home "To pay"

A bill is an invoice a dealer sends to the owner. In the pilot, bills come
from the demo dealer portal (section 16).

Status: `pending` → `accepted` → `paid`, or `pending` → `rejected`. A bill
the dealer takes back while pending becomes `withdrawn`.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/bills` | List, newest first. Filter: `status` |
| `GET` | `/bills/{id}` | One bill, with a suggested product for each line |
| `POST` | `/bills/{id}/accept` | Accept it and add its lines to stock. With `"payNow": true` the response also has an eSewa checkout link |
| `POST` | `/bills/{id}/reject` | `{ "reason": "Wrong quantity" }`. Nothing changes in stock |
| `POST` | `/bills/{id}/mark-paid` | Paid in cash: all, or a part with `{ "amountPaisa": … }` |
| `POST` | `/bills/{id}/returns` | Goods go back to the dealer. See [Returns](#returns) |
| `POST` | `/bills/{id}/payments/esewa` | Start paying with eSewa; returns `{ "paymentId", "flow", "checkoutUrl" }`. `?flow=intent` books with eSewa and `checkoutUrl` opens the eSewa app |

### Returns

A return works on an issued invoice (unpaid or paid) or an accepted or paid bill. Send the
lines and how much of each comes back; the same line can come back over several returns.

```json
{
  "lines": [{ "lineId": "…", "quantity": "1.5" }],
  "refundMethod": "Cash",
  "reason": "Too much"
}
```

- `refundMethod` (`"Cash"` or `"eSewa"`) is needed when money goes back; the app records how the
  money went back, it does not move it. Money goes back only for what was paid beyond what the
  invoice is now worth: on a part-paid invoice, the return first comes off what is still owed.
- The value is each line's share of its total, less the same share of the discount. The return
  that brings back the last of everything takes exactly what is left.
- **Before paying**, the value comes off what is owed: `amountDuePaisa` drops, and the pay link,
  the share text and eSewa ask for the new amount. **After paying**, it is written as a minus
  sale (customer) or a minus expense (dealer), so every report subtracts it.
- Stock goes back in for a customer, out for a dealer (`409 insufficient_stock` if it is no
  longer there). When every line is back, the status becomes `returned`.
- The customer gets the message in the demo messenger (if they have a phone number) and
  `messageText` to share; the dealer portal gets a `goods_returned` alert.
- `409 payment_in_progress` while an eSewa payment for it is still open.

Response: `{ "invoice", "returnRecord", "messageText", "customerMessaged" }`. Every invoice and
bill also carries `returnedPaisa`, `paidPaisa`, `amountDuePaisa` (total − returned − paid),
`returns` and, on each line, `returnedQuantity`.

**Part payments.** An invoice or bill can be paid in several parts (cash, or eSewa for what is
left). It stays `unpaid` (`accepted` for a bill) with `paidPaisa` growing until nothing is owed,
then becomes `paid`. Each part is its own sale or expense record ("· part payment",
"· final payment"). The pay link always asks for what is still owed.

A bill has the same shape as an invoice, with `dealer` in place of
`customer` and each line carrying a `match`:

```json
"match": { "productId": "prd_…", "productName": "Jeera masino rice", "reason": "same_name" }   // or null
```

`POST /bills/{id}/accept` names what to do with each line:

```json
{
  "lines": [
    { "lineId": "lin_1", "action": "add_to_product", "productId": "prd_…" },
    { "lineId": "lin_2", "action": "add_to_product", "productId": "prd_…", "stockQuantity": "24" },
    { "lineId": "lin_3", "action": "create_product", "name": "Mustard oil 1 L", "pricePaisa": 32000, "lowStockThreshold": "5" },
    { "lineId": "lin_4", "action": "no_stock" }
  ],
  "payNow": false
}
```

**Rules**

- Every line needs an action. `stockQuantity` converts units when the
  bill's unit differs from the product's (2 dozen → 24 pcs).
- Accepting adds the stock, records the movements and sets `accepted` in
  one database transaction, then alerts the dealer.
- Rejecting alerts the dealer with the reason.
- Only an accepted bill can be paid, now or later. Paying creates one
  `expense` transaction (category "Stock purchase") with `invoiceId` set.
  Until then the bill counts under "To pay".

## 12. Payments with eSewa — pay page, invoice and bill screens

The pilot uses eSewa's two flows. **ePay** is a web checkout for computers:
the payer's browser sends a signed form to eSewa, the payer logs in with an
eSewa ID, and eSewa sends the browser back to BizAble. **Intent** is for
phones: BizAble books the payment with eSewa and gets a link that opens the
eSewa app, where the payer enters their MPIN; eSewa then calls BizAble back.
Until eSewa's test servers can be reached, both go to BizAble's own stand-in
for eSewa (`ESEWA_MODE=standin`, see `backend/README.md`), which follows
eSewa's published rules. The QR on
an invoice holds BizAble's pay link, which a phone camera opens. It is not
a merchant QR for the eSewa app's scanner, which needs a registered
merchant.

**How a payment goes**

1. The payer opens the pay link: a customer from the QR or a shared
   message, an owner from the **Pay** button on a bill or the dealer's QR.
2. The pay page shows the business, bill number, items, total and status.
   **Pay with eSewa** asks the server for a new payment attempt with its own
   `transaction_uuid`. On a phone browser it uses Intent and opens the
   returned link; anywhere else it sends ePay's signed form.
3. ePay sends the browser to `success_url` with `?data=<base64 JSON>`, or to
   `failure_url`. Intent posts a signed callback to BizAble and sends the
   payer to the return address.
4. The server checks the signature of `data` or the callback, then asks
   eSewa's status API. Only ePay `COMPLETE` (same `transaction_uuid` and
   total) or Intent `SUCCESS` counts. **A redirect or callback alone never
   marks anything paid.**
5. One database transaction marks the attempt complete and the invoice or
   bill paid, records the sale or expense, and queues the alerts. Then the
   push goes out.
6. A check also runs when the app or pay page asks for a payment's status,
   and every minute for attempts still pending, so a lost redirect still
   ends in the right state.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/public/pay/{token}` | The invoice or bill for the pay page. No sign-in |
| `POST` | `/public/pay/{token}/esewa` | Start an attempt. Body `{ "flow": "epay" }` (default) returns `{ "paymentId", "flow", "formUrl", "fields": {…} }`; `{ "flow": "intent" }` returns `{ "paymentId", "flow", "deeplink" }` |
| `POST` | `/payments/esewa/intent/callback/{paymentId}` | eSewa's Intent callback. Checks its signature, keeps it, asks the status API |
| `GET` | `/payments/esewa/intent/return/{paymentId}` | Where the eSewa app sends the payer back. Asks the status API, then sends the browser to the pay page |
| `GET` | `/payments/esewa/success/{paymentId}` | eSewa's return. Checks the `?data=` signature, asks the status API, then sends the browser back to the pay page |
| `GET` | `/payments/esewa/failure/{paymentId}` | Asks the status API; an attempt eSewa never saw becomes `canceled`. Then sends the browser back |
| `GET` | `/payments/{id}` | Status of one attempt. The app checks it after the browser closes |

The payment id is in the path because eSewa appends its own `?data=` to the
success address. These pages are served outside `/v1`:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/pay/{token}` | The pay page the QR and shared link open |
| `GET` | `/pay/{token}/qr.png` | The pay link's QR, without sign-in (the dealer portal shows it) |
| `GET` | `/pay/checkout/{paymentId}` | Posts the signed form to eSewa straight away. This is the `checkoutUrl` the bill routes return |

Form fields sent to eSewa:

| Field | Value |
| --- | --- |
| `amount` | The total, in rupees with two decimals (`990.00`) |
| `tax_amount`, `product_service_charge`, `product_delivery_charge` | `0` |
| `total_amount` | Same as `amount` |
| `transaction_uuid` | The payment attempt's id; never reused |
| `product_code` | `ESEWA_PRODUCT_CODE` (`EPAYTEST` in the test environment) |
| `success_url`, `failure_url` | The two `/payments/esewa/*` routes |
| `signed_field_names` | `total_amount,transaction_uuid,product_code` |
| `signature` | Base64 of HMAC-SHA256 over `total_amount=990.00,transaction_uuid=…,product_code=EPAYTEST` with `ESEWA_SECRET_KEY` |

With `ESEWA_MODE=test` the form is posted to
`https://rc-epay.esewa.com.np/api/epay/main/v2/form` and status checks go to
`https://rc.esewa.com.np/api/epay/transaction/status/?product_code=…&total_amount=…&transaction_uuid=…`.
ePay status values: `COMPLETE`, `PENDING`, `FULL_REFUND`, `PARTIAL_REFUND`,
`AMBIGUOUS`, `NOT_FOUND` and `CANCELED`.

Intent (`ESEWA_MODE=test`: `https://rc-checkout.esewa.com.np/api/client/intent/payment/{book,status,cancel}`):

| Step | What BizAble sends |
| --- | --- |
| Book | `product_code` (`INTENT`), `amount` (a JSON number: `800`, `990.5`), `transaction_uuid`, `callback_url`, `redirect_url`, `properties` (`bill_number`, `pay_to`), signed over `product_code,amount,transaction_uuid` with `ESEWA_INTENT_KEY` |
| Status | `booking_id`, `product_code`, `correlation_id`, signed over those three |

Intent status values: `BOOKED`, `PENDING`, `SUCCESS`, `FAILED`, `CANCELED`
and `REVERTED`. eSewa's callback is signed over
`product_code,amount,reference_code,correlation_id,status`.

**Rules**

- The amount must equal the total. There are no partial payments.
- An invoice can have several attempts, but only one completes. If a
  second one ever completes, it is recorded and flagged for a manual refund.
- The pay link is a random 128-bit token. The page shows the business
  name, bill number, items, total and status. It never shows the customer's
  phone number. A cancelled or paid invoice shows its status and no Pay
  button.
- In the test environment every payment goes to eSewa's test merchant.
  For real money, each business needs its own eSewa merchant account. That
  is outside the pilot.

## 13. Notifications — Home bell, push

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/notifications` | Newest first. Includes `unreadCount` for the bell dot |
| `POST` | `/notifications/{id}/read` | Mark one as read |
| `POST` | `/notifications/read-all` | Mark all as read |
| `POST` | `/devices` | Register an FCM push token: `{ "token": "…", "platform": "android" }` |
| `DELETE` | `/devices/{token}` | Unregister on logout |

| Type | Example | Sent when |
| --- | --- | --- |
| `invoice_paid` | "Sita Gurung paid Rs 990 for INV-0042." | eSewa confirms a customer's payment |
| `bill_received` | "New bill from Ram Traders: Rs 12,400." | A dealer sends a bill |
| `bill_withdrawn` | "Ram Traders took back bill RT-0012." | A dealer withdraws a pending bill |
| `bill_paid` | "You paid Ram Traders Rs 12,400." | eSewa confirms the owner's payment |
| `low_stock` | "Only 3 Dhaka tote bags left." | Stock moves **across** the threshold, not on every sale after that |
| `weekly_summary` | "Your weekly summary is ready." | The weekly insight is written |

Push uses Firebase Cloud Messaging, as a data message
`{ "type", "id", "notificationId", "title", "body" }`, where `id` is the
invoice, bill or product. Tapping it opens that invoice or bill.
In the app, an alert also plays a sound, vibrates, shows a banner, is
announced to screen readers and is read aloud when Voice Assisted is on.

## 14. Sync and offline

The app keeps working without signal: a sale or purchase recorded offline is
queued on the phone with its own `Idempotency-Key` and sent with
`POST /transactions` when the connection is back, so a retry never records it
twice. If the goods are gone by then, the server answers
`409 insufficient_stock` and the app shows the record as needing attention.
Invoices, bills and payments need a connection.

Later, for several phones on one shop:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/sync?since=<cursor>` | Records changed since the cursor, including deletions, for transactions, products, customers and invoices |
| `POST` | `/sync/batch` | Up to 100 queued creates, each with its own `Idempotency-Key`; returns the result for each one |

Invoices can be drafted offline, but issuing one needs a connection: it
takes a number and makes a pay link.

## 15. Import and export — Profile → Import and export, Inventory → CSV

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/data/export/products` | The inventory as CSV: `{ "filename", "csv", "rows" }`. Columns: name, unit, selling_price, cost_price, stock, low_stock_at, tracks_stock |
| `GET` | `/data/export/records?from=&to=` | Sales and purchases as CSV. Columns: date, type (sale, purchase, expense), description, category, product, quantity, unit, unit_price, amount, payment_method |
| `POST` | `/data/import/products` | `{ "csv": "…", "commit": false }` checks the file and returns a row-by-row preview; `"commit": true` saves the good rows. A product with the same name is updated, and its stock is set to the file's count |
| `POST` | `/data/import/records` | The same for past records. Imported records do not move stock |

Common spreadsheet headings are understood ("Item", "Price (Rs)", "Qty"…).
At most 2,000 rows and 1 MB a file. The preview's rows are
`{ "line", "summary", "action": "create" | "update" | "skip", "problem" }`.

Later: `GET /invoices/{id}/pdf`, one invoice as a PDF.

## 16. Demo web app — for demonstrations only

A small website served by the same FastAPI service (Jinja templates, no
separate frontend build). It runs only when `DEMO_MODE=true`, which is set
in the demo deployment and never in production. Every page shows a "Demo"
banner, and nothing uses WhatsApp's or eSewa's branding.

**Dealer portal** (`/demo/dealer`)

- Choose one of the pre-made dealers. There is no sign-in. The seed has
  *Ram Traders* (groceries, Kathmandu) and *Himal Craft Supplies* (craft
  materials, Pokhara).
- See every BizAble shop in the demo deployment: name, owner, location and
  open bills.
- Make a bill for any shop: items, quantity, unit, rate and discount. The
  shop's phone gets a `bill_received` push.
- Follow sent bills as they change: Pending, Accepted, Rejected (with the
  reason) or Paid. An alerts feed shows each change as it happens, such as
  "Sarita Handicrafts accepted RT-0012".
- An accepted bill shows the QR of its pay link, so the owner can scan it
  with the phone to pay.

**Demo messenger** (`/demo/messenger`)

- A phone-style chat list with one conversation per customer number.
- When an owner shares an invoice to the demo messenger, a message appears:
  the shop name, customer name and number, bill number, amount to pay and
  pay link.
- The presenter, playing the customer, taps the link, pays on eSewa's test
  checkout and returns. The message changes to "Paid", and the owner's
  phone gets the `invoice_paid` push.

These routes are served at the root of the service, outside `/v1`.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/demo/api/dealers` | The pre-made dealers |
| `GET` | `/demo/api/shops` | Every business in the demo deployment, with `hasOwner` (someone signs in to it, so its phone gets the alerts) |
| `POST` | `/demo/api/dealers/{dealerId}/bills` | Make and send a bill to a shop |
| `GET` | `/demo/api/dealers/{dealerId}/bills` | That dealer's bills and their status |
| `POST` | `/demo/api/dealers/{dealerId}/bills/{id}/withdraw` | Take back a pending bill |
| `GET` | `/demo/api/dealers/{dealerId}/events` | Server-sent events: accepted, rejected, paid |
| `GET` | `/demo/api/messenger/conversations` | Conversations, newest first |
| `GET` | `/demo/api/messenger/conversations/{phone}` | Messages to one number |
| `GET` | `/demo/api/messenger/events` | Server-sent events: new messages and paid updates |

## What the app has to change when this lands

Done in `mobile/` except item 5 (the assistant and marketing endpoints are
not built yet) and item 7's `tracksStock` editing. See `mobile/README.md`.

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
7. Change `Product.stock` and transaction quantities from `int` to a
   decimal type, and add `unit` and `tracksStock` to `Product`.
8. New screens: an **Invoices** list, the invoice form (customer, lines,
   discount, total), invoice detail with its QR, Share and Mark paid, and a
   **Bills** inbox with Accept, Reject and Pay. Home gets "To collect" and
   "To pay".
9. Packages: `firebase_messaging` for push, `qr_flutter` to draw the QR,
   `share_plus` for the share sheet and `url_launcher` to open eSewa's
   checkout in the browser.

## Suggested build order

1. Auth (Google, then guest), business, preferences
2. Products with units and decimal stock, transactions with the stock rule
3. Customers and invoices: form, sums, issue, cancel, cash payment
4. Pay page, eSewa test payments, devices and push
5. Demo web app: dealer portal, bills (accept, reject, pay), demo messenger
6. Reports, with "To collect" and "To pay"
7. Assistant interpret (text, including invoice drafts), then voice
8. Insights wording, marketing generation
9. Sync/offline, export

The tables behind these endpoints, and how the service runs on Render and
Neon, are in [docs/BACKEND_PLAN.md](docs/BACKEND_PLAN.md). The code is in
[backend/](backend/README.md); steps 1 to 6 are built.
