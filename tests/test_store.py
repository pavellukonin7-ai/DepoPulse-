import asyncio
import sqlite3
from datetime import datetime
from pathlib import Path

import pytest
import pytest_asyncio

from depopulse.domain import Settings, parse_shift
from depopulse.store import Store
from scripts.backup import backup


@pytest_asyncio.fixture
async def store(tmp_path):
    db = await Store(str(tmp_path / "data" / "test.db")).open()
    await db.save_profile(1, "2026-12", 3, Settings(depot="A", rate="350", norm="168"))
    await db.save_profile(2, "2026-12", 5, Settings(depot="B", rate="400", norm="160"))
    yield db
    await db.close()


async def test_user_isolation_and_ownership(store):
    shift = await store.add(1, parse_shift("12.12 04:30 - 16:15", 2026))
    assert await store.shifts(2) == []
    assert (await store.settings(2, "2026-12")).rate == "400"
    assert not await store.delete(2, shift.id)
    assert not await store.done(2, shift.id, datetime(2027, 1, 1))
    assert len(await store.shifts(1)) == 1
    assert await store.delete(1, shift.id)


async def test_overlap_duplicate_and_plans(store):
    await store.add(1, parse_shift("12.12 22:00 - 06:00", 2026, True))
    for text in ["12.12 22:00 - 06:00", "13.12 05:00 - 09:00", "12.12 21:00 - 23:00"]:
        with pytest.raises(ValueError, match="пересекается"):
            await store.add(1, parse_shift(text, 2026))
    await store.add(1, parse_shift("13.12 06:00 - 10:00", 2026))
    await store.add(2, parse_shift("12.12 22:00 - 06:00", 2026))
    assert len(await store.shifts(1)) == 2


async def test_concurrent_duplicate_only_inserted_once(store):
    shift = parse_shift("12.12 22:00 - 06:00", 2026)
    results = await asyncio.gather(store.add(1, shift), store.add(1, shift), return_exceptions=True)
    assert sum(isinstance(item, ValueError) for item in results) == 1
    assert len(await store.shifts(1)) == 1


async def test_done_requires_ended_plan(store):
    shift = await store.add(1, parse_shift("12.12 22:00 - 06:00", 2026, True))
    assert not await store.done(1, shift.id, datetime(2026, 12, 13, 5, 59))
    assert await store.done(1, shift.id, datetime(2026, 12, 13, 6))
    assert not await store.done(1, shift.id, datetime(2026, 12, 13, 7))
    assert not (await store.shifts(1))[0].planned


async def test_month_settings_do_not_reprice_previous_month(store):
    await store.save_profile(1, "2027-01", 3, Settings(depot="A", rate="500", norm="120"))
    assert (await store.settings(1, "2026-12")).rate == "350"
    assert (await store.settings(1, "2027-01")).rate == "500"
    assert (await store.user(1))["active_month"] == "2027-01"
    await store.select_month(1, "2026-12")
    assert (await store.user(1))["active_month"] == "2026-12"


async def test_clock_locked_after_shift_and_transaction_rolls_back(store):
    await store.add(1, parse_shift("12.12 06:00 - 10:00", 2026))
    with pytest.raises(ValueError, match="закреплены"):
        await store.save_profile(1, "2026-12", 5, Settings(rate="1"))
    assert (await store.user(1))["offset"] == 3
    assert (await store.settings(1, "2026-12")).rate == "350"
    await store.save_profile(1, "2026-12", 3, Settings(rate="400"))
    assert (await store.settings(1, "2026-12")).rate == "400"


async def test_breaks_survive_restart_and_month_query(store):
    shift = await store.add(1, parse_shift("31.12 22:00 - 06:00 | Окно | перерыв 01:00-01:30", 2026))
    other = await Store(store.path).open()
    try:
        assert (await other.shifts(1, "2026-12"))[0] == shift
        assert (await other.shifts(1, "2027-01"))[0] == shift
        assert await other.shifts(1, "2027-02") == []
    finally:
        await other.close()


async def test_online_backup_includes_wal(store, tmp_path):
    await store.add(1, parse_shift("12.12 22:00 - 06:00", 2026))
    result = backup(Path(store.path), tmp_path / "backups")
    with sqlite3.connect(result) as restored:
        assert restored.execute("PRAGMA quick_check").fetchone()[0] == "ok"
        assert restored.execute("SELECT count(*) FROM shifts").fetchone()[0] == 1
        assert restored.execute("SELECT count(*) FROM users").fetchone()[0] == 2
