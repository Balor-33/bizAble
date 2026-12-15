"""Idempotency-Key support: a retried POST returns the first response."""

import hashlib
import json
from typing import Any, Awaitable, Callable
from uuid import UUID

from fastapi import Request
from fastapi.encoders import jsonable_encoder
from fastapi.responses import JSONResponse
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..errors import AppError
from ..models import IdempotencyKey


async def run_once(
    request: Request,
    session: AsyncSession,
    user_id: UUID,
    body: Any,
    handler: Callable[[], Awaitable[Any]],
    status_code: int = 201,
) -> JSONResponse:
    """Run `handler` (which must not commit), store its response with the key, then commit."""
    key = request.headers.get("idempotency-key")
    if key is not None and not (1 <= len(key) <= 200):
        raise AppError(422, "validation_failed", "The Idempotency-Key header is too long.")
    request_hash = hashlib.sha256(
        (request.method + request.url.path + json.dumps(jsonable_encoder(body), sort_keys=True)).encode()
    ).hexdigest()
    if key:
        saved = (
            await session.execute(
                select(IdempotencyKey).where(IdempotencyKey.user_id == user_id, IdempotencyKey.key == key)
            )
        ).scalar_one_or_none()
        if saved is not None:
            if saved.request_hash != request_hash:
                raise AppError(
                    422, "idempotency_key_reused",
                    "This Idempotency-Key was already used for a different request.",
                )
            return JSONResponse(saved.response_body, status_code=saved.response_status,
                                headers={"Idempotent-Replay": "true"})
    result = jsonable_encoder(await handler(), by_alias=True)
    if key:
        session.add(IdempotencyKey(user_id=user_id, key=key, request_hash=request_hash,
                                   response_status=status_code, response_body=result))
    await session.commit()
    return JSONResponse(result, status_code=status_code)
