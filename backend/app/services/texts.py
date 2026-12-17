"""Notification and message wording in the owner's language."""

from datetime import date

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
    "credit_overdue": {
        "en": ("Overdue credit", "Customers past their due date: {count}. {amount} still to collect."),
        "ne": ("म्याद नाघेको उधारो", "म्याद नाघेका ग्राहक: {count} जना। {amount} उठाउन बाँकी।"),
    },
    "weekly_summary": {
        "en": ("Weekly summary", "Your weekly summary is ready."),
        "ne": ("साप्ताहिक सारांश", "तपाईंको साप्ताहिक सारांश तयार छ।"),
    },
}


def render(kind: str, language: str, **params: str) -> tuple[str, str]:
    title, body = TEXTS[kind].get(language, TEXTS[kind]["en"])
    return title.format(**params), body.format(**params)


# ---- Messages the owner sends to customers, in the sender's language and calendar ----

MESSAGES: dict[str, dict[str, str]] = {
    "en": {
        "greeting": "Namaste {name},",
        "reminder": "A friendly reminder from {shop}: {amount} is still due.",
        "due": ", due {day}",
        "was_due": ", was due {day}",
        "pay_link": " (pay: {url})",
        "reminder_end": "You can pay with eSewa using the links, or in cash at the shop. Thank you!",
        "bill": "{shop} — Bill {number}",
        "receipt": "{shop} — Receipt {number}",
        "for": "For: {who}",
        "total_paid": "Total: {total}, paid so far: {paid}",
        "to_pay": "Amount to pay: {amount}",
        "pay_by": "Please pay by: {day}",
        "pay_esewa": "Pay with eSewa: {url}",
        "discount": "Discount: − {amount}",
        "total": "Total: {amount}",
        "paid_cash": "Paid in cash{on}. Thank you!",
        "paid_esewa": "Paid in eSewa{on}. Thank you!",
        "on": " on {day}",
    },
    "ne": {
        "greeting": "नमस्ते {name},",
        "reminder": "{shop} बाट सम्झना: {amount} तिर्न बाँकी छ।",
        "due": ", म्याद {day}",
        "was_due": ", म्याद {day} मा सकियो",
        "pay_link": " (तिर्न: {url})",
        "reminder_end": "लिङ्कबाट eSewa मा, वा पसलमा नगद तिर्न सक्नुहुन्छ। धन्यवाद!",
        "bill": "{shop} — बिल {number}",
        "receipt": "{shop} — रसिद {number}",
        "for": "ग्राहक: {who}",
        "total_paid": "जम्मा: {total}, तिरिसकेको: {paid}",
        "to_pay": "तिर्न बाँकी: {amount}",
        "pay_by": "{day} सम्ममा तिर्नुहोस्",
        "pay_esewa": "eSewa बाट तिर्नुहोस्: {url}",
        "discount": "छुट: − {amount}",
        "total": "जम्मा: {amount}",
        "paid_cash": "नगद तिरियो{on}। धन्यवाद!",
        "paid_esewa": "eSewa बाट तिरियो{on}। धन्यवाद!",
        "on": " ({day})",
    },
}

UNITS_NE = {"pcs": "वटा", "kg": "केजी", "g": "ग्राम", "l": "लिटर", "ml": "मिलिलिटर", "m": "मिटर",
            "dozen": "दर्जन", "packet": "प्याकेट", "hour": "घण्टा", "job": "काम", "session": "सत्र"}
BS_MONTHS = {
    "en": ["Baishakh", "Jestha", "Asar", "Shrawan", "Bhadra", "Ashwin",
           "Kartik", "Mangsir", "Poush", "Magh", "Falgun", "Chaitra"],
    "ne": ["बैशाख", "जेठ", "असार", "साउन", "भदौ", "असोज", "कात्तिक", "मंसिर", "पुस", "माघ", "फागुन", "चैत"],
}
_NE_DIGITS = str.maketrans("0123456789", "०१२३४५६७८९")


class Wording:
    """How one person writes: their language ("en"/"ne") and calendar ("ad"/"bs")."""

    def __init__(self, language: str = "en", calendar: str = "ad"):
        self.language = language if language in MESSAGES else "en"
        self.calendar = calendar

    def __call__(self, key: str, **params: str) -> str:
        return MESSAGES[self.language][key].format(**params)

    def digits(self, text: str) -> str:
        return text.translate(_NE_DIGITS) if self.language == "ne" else text

    def rs(self, paisa: int) -> str:
        from .money import format_rs
        text = format_rs(paisa)
        return self.digits(text.replace("Rs ", "रु ")) if self.language == "ne" else text

    def unit(self, unit: str) -> str:
        return UNITS_NE.get(unit, unit) if self.language == "ne" else unit

    def day(self, d: date, year: bool = True) -> str:
        """2 Magh 2083 / 16 Jan 2027, in the calendar and digits chosen."""
        if self.calendar == "bs":
            import nepali_datetime
            bs = nepali_datetime.date.from_datetime_date(d)
            text = f"{bs.day} {BS_MONTHS[self.language][bs.month - 1]}" + (f" {bs.year}" if year else "")
        else:
            text = f"{d.day} {d.strftime('%b')}" + (f" {d.year}" if year else "")
        return self.digits(text)
