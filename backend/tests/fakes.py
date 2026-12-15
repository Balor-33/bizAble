from app.errors import AppError
from app.services.esewa import StatusResult
from app.services.money import esewa_amount


def fake_google(token: str) -> dict:
    if not token.startswith("google:"):
        raise AppError(401, "invalid_google_token", "Google sign-in could not be confirmed. Please try again.")
    _, sub, email, name = token.split(":", 3)
    return {"sub": sub, "email": email, "name": name, "iss": "https://accounts.google.com"}


class FakeEsewa:
    """Answers the status API. Payments marked paid report COMPLETE; others NOT_FOUND."""

    def __init__(self):
        self.answers: dict[str, str] = {}
        self.amounts: dict[str, str] = {}
        self.calls: list[str] = []

    def pay(self, transaction_uuid: str, status: str = "COMPLETE", amount: str | None = None):
        self.answers[transaction_uuid] = status
        if amount:
            self.amounts[transaction_uuid] = amount

    async def check(self, transaction_uuid: str, total_paisa: int) -> StatusResult:
        self.calls.append(transaction_uuid)
        status = self.answers.get(transaction_uuid, "NOT_FOUND")
        amount = self.amounts.get(transaction_uuid, esewa_amount(total_paisa))
        return StatusResult(status, amount if status == "COMPLETE" else None,
                            "REF123" if status == "COMPLETE" else None, {"status": status})
