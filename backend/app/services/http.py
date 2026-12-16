"""Outgoing HTTP calls (to eSewa, and the stand-in's callbacks). Tests route them into the app."""

import httpx

# Tests set this to an ASGI transport so calls to PUBLIC_BASE_URL reach the app in-process.
transport: httpx.AsyncBaseTransport | None = None


def client(timeout: float = 10) -> httpx.AsyncClient:
    return httpx.AsyncClient(timeout=timeout, transport=transport)
