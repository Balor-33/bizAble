"""Notification and message wording in the owner's language."""

TEXTS: dict[str, dict[str, tuple[str, str]]] = {
    "invoice_paid": {
        "en": ("Payment received", "{customer} paid {amount} for {number}."),
        "ne": ("भुक्तानी प्राप्त भयो", "{customer} ले {number} को {amount} तिर्नुभयो।"),
    },
    "bill_received": {
        "en": ("New bill from {dealer}", "New bill from {dealer}: {amount}."),
        "ne": ("{dealer} बाट नयाँ बिल", "{dealer} बाट नयाँ बिल: {amount}।"),
    },
    "bill_withdrawn": {
        "en": ("Bill taken back", "{dealer} took back bill {number}."),
        "ne": ("बिल फिर्ता लिइयो", "{dealer} ले बिल {number} फिर्ता लिनुभयो।"),
    },
    "bill_paid": {
        "en": ("Bill paid", "You paid {dealer} {amount}."),
        "ne": ("बिल तिरियो", "तपाईंले {dealer} लाई {amount} तिर्नुभयो।"),
    },
    "low_stock": {
        "en": ("Low stock", "Only {stock} {unit} of {product} left."),
        "ne": ("स्टक कम छ", "{product} अब {stock} {unit} मात्र बाँकी छ।"),
    },
    "weekly_summary": {
        "en": ("Weekly summary", "Your weekly summary is ready."),
        "ne": ("साप्ताहिक सारांश", "तपाईंको साप्ताहिक सारांश तयार छ।"),
    },
}


def render(kind: str, language: str, **params: str) -> tuple[str, str]:
    title, body = TEXTS[kind].get(language, TEXTS[kind]["en"])
    return title.format(**params), body.format(**params)
