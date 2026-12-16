"""BizAble API: the app's /v1 API, the public pay page and the demo web app."""

import asyncio
import contextlib
import logging
import time
import uuid
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.staticfiles import StaticFiles
from sqlalchemy import text

from . import errors, jobs
from .config import get_settings
from .db import dispose_engine, get_engine
from .routers import (
    auth, bills, business, customers, data, demo, esewa_standin, invoices, notifications, orders, payments, products,
    reports, transactions, web,
)

log = logging.getLogger("bizable")


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    if settings.jwt_secret == "change-me" or len(settings.jwt_secret) < 32:
        log.warning("JWT_SECRET is missing or short; set a random value of 32+ characters")
    if settings.allow_dev_login:
        log.warning("ALLOW_DEV_LOGIN is on: anyone can sign in by email. Local development only")
    task = asyncio.create_task(jobs.loop()) if settings.jobs_enabled else None
    yield
    if task:
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await task
    await dispose_engine()


def create_app() -> FastAPI:
    settings = get_settings()
    logging.basicConfig(level=settings.log_level.upper(), format="%(asctime)s %(levelname)s %(name)s %(message)s")
    app = FastAPI(title="BizAble API", version="1.0.0", lifespan=lifespan)
    errors.install(app)
    if settings.allow_dev_login:
        # Local only: lets `flutter run -d chrome` (any localhost port) call the API.
        from fastapi.middleware.cors import CORSMiddleware
        app.add_middleware(CORSMiddleware, allow_origin_regex=r"http://(localhost|127\.0\.0\.1):\d+",
                           allow_methods=["*"], allow_headers=["*"])

    @app.middleware("http")
    async def request_log(request: Request, call_next):
        # Logs carry ids, routes and status codes only: never names, phones or amounts.
        request_id = request.headers.get("x-request-id") or uuid.uuid4().hex[:12]
        started = time.perf_counter()
        response = await call_next(request)
        response.headers["X-Request-ID"] = request_id
        route = request.scope.get("route")
        log.info("%s %s %s %d %.0fms", request_id, request.method, getattr(route, "path", "-"),
                 response.status_code, (time.perf_counter() - started) * 1000)
        return response

    @app.get("/health", include_in_schema=False)
    async def health() -> dict:
        async with get_engine().connect() as connection:
            await connection.execute(text("SELECT 1"))
        return {"status": "ok", "database": "ok"}

    for router in (auth.router, business.router, products.router, transactions.router, customers.router,
                   invoices.router, bills.router, payments.router, notifications.router, reports.router,
                   orders.router, data.router):
        app.include_router(router, prefix="/v1")
    app.include_router(web.pages)
    if settings.demo_mode:
        app.include_router(demo.router)
        app.include_router(web.demo_pages)
    if settings.esewa_mode == "standin":
        app.include_router(esewa_standin.router)
    app.mount("/static", StaticFiles(directory=str(Path(__file__).parent / "web" / "static")), name="static")
    return app


app = create_app()
