"""Database setup — SQLAlchemy async engine.

Default backend is SQLite (file: ./vayallink.db) so the prototype runs with
zero external services. To switch to PostgreSQL (production), set the
DATABASE_URL environment variable and install asyncpg:

    pip install asyncpg
    export DATABASE_URL="postgresql+asyncpg://user:pass@host:5432/vayallink"

The ORM models in models.py are database-agnostic, so no other code changes
are needed.
"""
import os
from sqlalchemy.ext.asyncio import (
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase
from sqlalchemy.pool import NullPool


# Default to a local SQLite file. Override via env var for PostgreSQL.
DATABASE_URL = os.getenv(
    "DATABASE_URL",
    "sqlite+aiosqlite:///./vayallink.db",
)

# echo=False in production; set VAYALLINK_ECHO=1 to see SQL for debugging.
echo = os.getenv("VAYALLINK_ECHO", "0") == "1"

# SQLite: open a connection per session (NullPool). Connections are cheap and
# this avoids pooled connections being tied to one event loop.
_engine_kwargs = {"poolclass": NullPool} if DATABASE_URL.startswith("sqlite") else {}
engine = create_async_engine(DATABASE_URL, echo=echo, **_engine_kwargs)
async_session = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)


class Base(DeclarativeBase):
    """Declarative base for all ORM models."""
    pass


async def get_db() -> AsyncSession:
    """FastAPI dependency that yields a database session."""
    async with async_session() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise


async def init_db() -> None:
    """Create all tables. Called on application startup."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)


async def drop_db() -> None:
    """Drop all tables. Used by the seed script to reset demo data."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)
