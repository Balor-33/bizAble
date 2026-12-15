"""Database engine and the session dependency."""

from collections.abc import AsyncIterator
from uuid import uuid4

from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker, create_async_engine

from .config import get_settings

_engine: AsyncEngine | None = None
_sessionmaker: async_sessionmaker[AsyncSession] | None = None


def make_engine(url: str, *, pooled: bool = True) -> AsyncEngine:
    settings = get_settings()
    connect_args: dict = {"server_settings": {"timezone": "UTC"}}
    if settings.db_disable_statement_cache:
        # Neon's pooled endpoint runs PgBouncer in transaction mode, so a named
        # prepared statement may land on another server connection.
        connect_args["statement_cache_size"] = 0
        connect_args["prepared_statement_name_func"] = lambda: f"__asyncpg_{uuid4()}__"
    kwargs: dict = {"connect_args": connect_args, "pool_pre_ping": True}
    if pooled:
        kwargs.update(pool_size=5, max_overflow=5, pool_recycle=300)
    return create_async_engine(url, **kwargs)


def get_engine() -> AsyncEngine:
    global _engine, _sessionmaker
    if _engine is None:
        _engine = make_engine(get_settings().database_url)
        _sessionmaker = async_sessionmaker(_engine, expire_on_commit=False)
    return _engine


def sessionmaker() -> async_sessionmaker[AsyncSession]:
    get_engine()
    assert _sessionmaker is not None
    return _sessionmaker


async def dispose_engine() -> None:
    global _engine, _sessionmaker
    if _engine is not None:
        await _engine.dispose()
    _engine = None
    _sessionmaker = None


async def get_session() -> AsyncIterator[AsyncSession]:
    """One session per request. Routes commit explicitly; anything else rolls back."""
    async with sessionmaker()() as session:
        try:
            yield session
        except BaseException:
            await session.rollback()
            raise
