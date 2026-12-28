"""SQLite storage. Every query is scoped to the Telegram user ID."""

import json
from dataclasses import replace
from datetime import datetime
from pathlib import Path

import aiosqlite

from .domain import Settings, Shift, month_bounds


class Store:
    def __init__(self, path: str):
        self.path = path

    async def open(self):
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self.db = await aiosqlite.connect(self.path, isolation_level=None)
        self.db.row_factory = aiosqlite.Row
        await self.db.execute("PRAGMA journal_mode=WAL")
        await self.db.execute("PRAGMA foreign_keys=ON")
        await self.db.execute("PRAGMA busy_timeout=5000")
        # Handlers are serialized by event isolation; this lock also protects direct calls.
        import asyncio

        self.lock = asyncio.Lock()
        await self.db.executescript("""
            CREATE TABLE IF NOT EXISTS users (
                user_id INTEGER PRIMARY KEY, offset INTEGER NOT NULL,
                active_month TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS settings (
                user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
                month TEXT NOT NULL, payload TEXT NOT NULL,
                PRIMARY KEY (user_id, month)
            );
            CREATE TABLE IF NOT EXISTS shifts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
                start TEXT NOT NULL, end TEXT NOT NULL, kind TEXT NOT NULL,
                breaks TEXT NOT NULL, planned INTEGER NOT NULL CHECK (planned IN (0,1)),
                UNIQUE (user_id, start, end)
            );
            CREATE INDEX IF NOT EXISTS shifts_user_start ON shifts(user_id, start);
            PRAGMA user_version=1;
        """)
        return self

    async def close(self):
        await self.db.close()

    async def user(self, uid: int):
        async with self.db.execute("SELECT * FROM users WHERE user_id=?", (uid,)) as cur:
            row = await cur.fetchone()
        return dict(row) if row else None

    async def settings(self, uid: int, month: str) -> Settings | None:
        async with self.db.execute("SELECT payload FROM settings WHERE user_id=? AND month=?", (uid, month)) as cur:
            row = await cur.fetchone()
        return Settings(**json.loads(row[0])) if row else None

    async def save_profile(self, uid: int, month: str, offset: int, settings: Settings):
        month_bounds(month)
        async with self.lock:
            await self.db.execute("BEGIN IMMEDIATE")
            try:
                old = await self.user(uid)
                if old and old["offset"] != offset:
                    async with self.db.execute("SELECT 1 FROM shifts WHERE user_id=? LIMIT 1", (uid,)) as cur:
                        if await cur.fetchone():
                            raise ValueError("Часы учёта уже закреплены сменами. Сохраните прежний UTC-сдвиг.")
                await self.db.execute(
                    """INSERT INTO users VALUES (?,?,?)
                    ON CONFLICT(user_id) DO UPDATE SET offset=excluded.offset, active_month=excluded.active_month""",
                    (uid, offset, month),
                )
                await self.db.execute(
                    """INSERT INTO settings VALUES (?,?,?)
                    ON CONFLICT(user_id,month) DO UPDATE SET payload=excluded.payload""",
                    (uid, month, json.dumps(settings.to_dict(), ensure_ascii=False)),
                )
                await self.db.commit()
            except BaseException:
                await self.db.rollback()
                raise

    async def profiles(self, uid: int) -> dict:
        async with self.db.execute("SELECT month,payload FROM settings WHERE user_id=? ORDER BY month", (uid,)) as cur:
            return {r[0]: json.loads(r[1]) for r in await cur.fetchall()}

    async def select_month(self, uid: int, month: str):
        month_bounds(month)
        async with self.lock:
            await self.db.execute("UPDATE users SET active_month=? WHERE user_id=?", (month, uid))

    async def shifts(self, uid: int, month: str | None = None) -> list[Shift]:
        query = "SELECT * FROM shifts WHERE user_id=?"
        args = [uid]
        if month:
            start, end = month_bounds(month)
            query += " AND start<? AND end>?"
            args += [end.isoformat(), start.isoformat()]
        query += " ORDER BY start,id"
        async with self.db.execute(query, args) as cur:
            rows = await cur.fetchall()
        return [
            Shift(
                datetime.fromisoformat(r["start"]),
                datetime.fromisoformat(r["end"]),
                r["kind"],
                tuple((datetime.fromisoformat(a), datetime.fromisoformat(b)) for a, b in json.loads(r["breaks"])),
                bool(r["planned"]),
                r["id"],
            )
            for r in rows
        ]

    async def add(self, uid: int, shift: Shift) -> Shift:
        async with self.lock:
            await self.db.execute("BEGIN IMMEDIATE")
            try:
                async with self.db.execute(
                    """SELECT id FROM shifts
                    WHERE user_id=? AND start<? AND end>? LIMIT 1""",
                    (uid, shift.end.isoformat(), shift.start.isoformat()),
                ) as cur:
                    if await cur.fetchone():
                        raise ValueError("Смена пересекается с существующей записью, включая план. Проверьте /list.")
                async with self.db.execute(
                    "INSERT INTO shifts(user_id,start,end,kind,breaks,planned) VALUES (?,?,?,?,?,?)",
                    (
                        uid,
                        shift.start.isoformat(),
                        shift.end.isoformat(),
                        shift.kind,
                        json.dumps([(a.isoformat(), b.isoformat()) for a, b in shift.breaks]),
                        int(shift.planned),
                    ),
                ) as cur:
                    sid = cur.lastrowid
                await self.db.commit()
                return replace(shift, id=sid)
            except BaseException:
                await self.db.rollback()
                raise

    async def delete(self, uid: int, sid: int) -> bool:
        async with self.lock:
            async with self.db.execute("DELETE FROM shifts WHERE user_id=? AND id=?", (uid, sid)) as cur:
                return bool(cur.rowcount)

    async def done(self, uid: int, sid: int, now: datetime) -> bool:
        async with self.lock:
            async with self.db.execute(
                """UPDATE shifts SET planned=0
                WHERE user_id=? AND id=? AND planned=1 AND end<=?""",
                (uid, sid, now.isoformat()),
            ) as cur:
                return bool(cur.rowcount)
