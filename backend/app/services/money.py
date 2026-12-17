"""Every sum in paisa. Decimal with ROUND_HALF_UP, never floats."""

from decimal import ROUND_HALF_UP, Decimal

from ..errors import validation

QTY_PLACES = Decimal("0.001")


def to_paisa(value: Decimal) -> int:
    return int(value.quantize(Decimal(1), rounding=ROUND_HALF_UP))


def line_total(quantity: Decimal, rate_paisa: int) -> int:
    return to_paisa(quantity * rate_paisa)


def discount(subtotal_paisa: int, kind: str | None, percent: Decimal | None, amount_paisa: int | None) -> int:
    if kind == "percent":
        assert percent is not None
        return to_paisa(subtotal_paisa * percent / 100)
    if kind == "amount":
        assert amount_paisa is not None
        if amount_paisa > subtotal_paisa:
            raise validation("The discount is more than the subtotal.", discount="Must not be more than the subtotal")
        return amount_paisa
    return 0


def esewa_amount(paisa: int) -> str:
    """99000 → "990.00", the form eSewa expects."""
    return f"{paisa // 100}.{paisa % 100:02d}"


def parse_amount(text: str) -> int:
    """eSewa's "990.0" or "1,000.0" → paisa."""
    return to_paisa(Decimal(text.replace(",", "")) * 100)


def _group_indian(n: int) -> str:
    s = str(n)
    if len(s) <= 3:
        return s
    head, tail = s[:-3], s[-3:]
    parts = []
    while len(head) > 2:
        parts.insert(0, head[-2:])
        head = head[:-2]
    if head:
        parts.insert(0, head)
    return ",".join(parts) + "," + tail


def format_rs(paisa: int) -> str:
    """99000 → "Rs 990"; 12460050 → "Rs 1,24,600.50"."""
    sign = "-" if paisa < 0 else ""
    paisa = abs(paisa)
    rupees, rest = divmod(paisa, 100)
    text = f"Rs {sign}{_group_indian(rupees)}"
    if rest:
        text += f".{rest:02d}"
    return text


def qty_str(value: Decimal | None) -> str | None:
    """Decimal → the API's string form, without trailing zeros: 2.500 → "2.5"."""
    if value is None:
        return None
    value = Decimal(value).quantize(QTY_PLACES)
    text = format(value.normalize(), "f")
    return text if text != "-0" else "0"


_ONES = ["", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
         "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
_TENS = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]


def _words(n: int) -> str:
    """1250000 → "twelve lakh fifty thousand": the Indian system, as bills in Nepal write it."""
    if n == 0:
        return "zero"
    parts = []
    for size, name in ((10_000_000, "crore"), (100_000, "lakh"), (1000, "thousand"), (100, "hundred")):
        if n >= size:
            parts.append(f"{_words(n // size)} {name}")
            n %= size
    if n >= 20:
        parts.append(_TENS[n // 10] + (f"-{_ONES[n % 10]}" if n % 10 else ""))
    elif n:
        parts.append(_ONES[n])
    return " ".join(parts)


def in_words(paisa: int) -> str:
    """560050 → "Rupees five thousand six hundred and fifty paisa only"."""
    rupees, rest = divmod(abs(paisa), 100)
    text = f"Rupees {_words(rupees)}"
    if rest:
        text += f" and {_words(rest)} paisa"
    return text + " only"
