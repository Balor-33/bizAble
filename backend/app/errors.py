"""One error shape for the whole API:
{"error": {"code": "...", "message": "A full sentence.", "fields": {...}, ...extra}}
"""

import logging
from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

log = logging.getLogger("bizable")


class AppError(Exception):
    def __init__(
        self,
        status: int,
        code: str,
        message: str,
        fields: dict[str, str] | None = None,
        **extra: Any,
    ) -> None:
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message
        self.fields = fields
        self.extra = extra

    def body(self) -> dict[str, Any]:
        error: dict[str, Any] = {"code": self.code, "message": self.message}
        if self.fields:
            error["fields"] = self.fields
        error.update(self.extra)
        return {"error": error}


def not_found(what: str = "record") -> AppError:
    return AppError(404, "not_found", f"That {what} was not found.")


def validation(message: str, **fields: str) -> AppError:
    return AppError(422, "validation_failed", message, fields or None)


def conflict(code: str, message: str, **extra: Any) -> AppError:
    return AppError(409, code, message, **extra)


_STATUS_CODES = {
    400: "bad_request", 401: "unauthorized", 403: "forbidden", 404: "not_found",
    405: "method_not_allowed", 409: "conflict", 429: "rate_limited",
}


def _field_name(loc: tuple) -> str:
    parts = [str(p) for p in loc if p not in ("body", "query", "path", "header")]
    return ".".join(parts) or "request"


def install(app: FastAPI) -> None:
    @app.exception_handler(AppError)
    async def _app_error(_: Request, exc: AppError) -> JSONResponse:
        return JSONResponse(exc.body(), status_code=exc.status)

    @app.exception_handler(RequestValidationError)
    async def _validation(_: Request, exc: RequestValidationError) -> JSONResponse:
        fields: dict[str, str] = {}
        for err in exc.errors():
            message = str(err.get("msg", "Invalid value."))
            message = message.removeprefix("Value error, ")
            fields.setdefault(_field_name(tuple(err.get("loc", ()))), message)
        body = AppError(422, "validation_failed", "Some details need fixing.", fields).body()
        return JSONResponse(body, status_code=422)

    @app.exception_handler(StarletteHTTPException)
    async def _http(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        code = _STATUS_CODES.get(exc.status_code, "error")
        message = exc.detail if isinstance(exc.detail, str) else "The request could not be completed."
        if exc.status_code == 404 and message == "Not Found":
            message = "That address does not exist."
        return JSONResponse({"error": {"code": code, "message": message}}, status_code=exc.status_code)

    @app.exception_handler(Exception)
    async def _unexpected(request: Request, exc: Exception) -> JSONResponse:
        # A bug. Logged with its request id (and sent to Sentry when SENTRY_DSN is set); the app
        # gets the same error shape as every other failure.
        request_id = getattr(request.state, "request_id", None)
        log.exception("unhandled error %s %s %s", request_id, request.method, request.url.path)
        body = {"error": {"code": "server_error",
                          "message": "Something went wrong on our side. Please try again.",
                          "requestId": request_id}}
        return JSONResponse(body, status_code=500, headers={"X-Request-ID": request_id} if request_id else None)
