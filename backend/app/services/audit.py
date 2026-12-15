from typing import Any
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from ..models import AuditLog


def audit(
    session: AsyncSession,
    *,
    business_id: UUID,
    table: str,
    record_id: UUID,
    action: str,
    user_id: UUID | None = None,
    actor: str = "user",
    before: dict[str, Any] | None = None,
    after: dict[str, Any] | None = None,
) -> None:
    session.add(
        AuditLog(
            business_id=business_id, user_id=user_id, actor=actor, table_name=table,
            record_id=record_id, action=action, before=_jsonable(before), after=_jsonable(after),
        )
    )


def _jsonable(data: dict[str, Any] | None) -> dict[str, Any] | None:
    if data is None:
        return None
    return {k: (v if isinstance(v, (int, bool, type(None))) else str(v)) for k, v in data.items()}
