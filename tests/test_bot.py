from datetime import datetime, timezone

import pytest_asyncio
from aiogram import Bot, Dispatcher
from aiogram.client.session.base import BaseSession
from aiogram.fsm.storage.memory import MemoryStorage, SimpleEventIsolation
from aiogram.methods import AnswerCallbackQuery, EditMessageText, SendDocument, SendMessage
from aiogram.types import CallbackQuery, Chat, Message, Update, User

from depopulse.bot import HELP, make_router
from depopulse.domain import Settings
from depopulse.store import Store


class OfflineTelegram(BaseSession):
    """Exercise actual aiogram filters, FSM, callbacks and serialization without network."""

    def __init__(self):
        super().__init__()
        self.calls = []

    async def close(self):
        pass

    async def make_request(self, bot, method, timeout=None):
        self.calls.append(method)
        if isinstance(method, AnswerCallbackQuery):
            return True
        if isinstance(method, (SendMessage, SendDocument, EditMessageText)):
            return Message(
                message_id=len(self.calls),
                date=datetime.now(timezone.utc),
                chat=Chat(id=int(method.chat_id), type="private"),
                text=getattr(method, "text", None),
            )
        raise AssertionError(f"Unexpected Telegram method: {type(method).__name__}")

    async def stream_content(self, *args, **kwargs):
        if False:
            yield b""


class Harness:
    def __init__(self, store, allowed=None):
        self.session = OfflineTelegram()
        self.bot = Bot("123456789:offline_test_token", session=self.session)
        self.dp = Dispatcher(storage=MemoryStorage(), events_isolation=SimpleEventIsolation())
        self.dp.include_router(make_router(store, allowed))
        self.counter = 0

    async def send(self, text, uid=1, group=False):
        self.counter += 1
        msg = Message(
            message_id=self.counter,
            date=datetime.now(timezone.utc),
            chat=Chat(id=uid, type="group" if group else "private"),
            from_user=User(id=uid, is_bot=False, first_name="Тест"),
            text=text,
        )
        await self.dp.feed_update(self.bot, Update(update_id=self.counter, message=msg))

    async def click(self, data, uid=1):
        self.counter += 1
        callback = CallbackQuery(
            id=str(self.counter),
            from_user=User(id=uid, is_bot=False, first_name="Тест"),
            chat_instance="offline",
            data=data,
            message=Message(message_id=100, date=datetime.now(timezone.utc), chat=Chat(id=uid, type="private")),
        )
        await self.dp.feed_update(self.bot, Update(update_id=self.counter, callback_query=callback))

    @property
    def text(self):
        return "\n".join(getattr(call, "text", "") or "" for call in self.session.calls)


@pytest_asyncio.fixture
async def app(tmp_path):
    store = await Store(str(tmp_path / "bot.db")).open()
    harness = Harness(store)
    yield harness, store
    await harness.dp.storage.close()
    await harness.dp.fsm.events_isolation.close()
    await harness.bot.session.close()
    await store.close()


async def test_full_registration_shift_summary_csv_and_deletion(app):
    h, store = app
    await h.send("/start")
    await h.send("Профиль")
    for answer in ["ТЧ-1", "машинист", "350,50", "168", "10", "15", "3"]:
        await h.send(answer)
    assert await store.user(1)
    await h.send("/month 2026-01")
    await h.send("/profile")
    for answer in ["ТЧ-1", "машинист", "350", "168", "0", "0", "3"]:
        await h.send(answer)
    await h.send("/set ytd 0")
    await h.send("Добавить смену")
    await h.send("09.01.2026 22:00 - 06:00 | Грузовой | перерыв 01:00-01:30")
    shifts = await store.shifts(1)
    assert len(shifts) == 1
    await h.send("Итог за месяц")
    assert "Всего: 7 ч 30 мин" in h.text
    assert "Оценка на руки" in h.text
    await h.send("Экспорт CSV")
    assert any(isinstance(c, SendDocument) for c in h.session.calls)
    await h.send("/list")
    await h.click(f"del:{shifts[0].id}")
    assert len(await store.shifts(1)) == 1  # prompt does not delete
    await h.click(f"confirm:{shifts[0].id}")
    assert await store.shifts(1) == []


async def test_validation_retains_state_and_cancel_interrupts(app):
    h, store = app
    await h.send("/profile")
    await h.send("Депо")
    await h.send("диспетчер")
    assert "Введите: машинист" in h.text
    await h.send("помощник")
    await h.send("NaN")
    assert "Введите число" in h.text
    await h.send("/cancel")
    await h.send("350")
    assert await store.user(1) is None
    assert "Выберите кнопку меню" in h.text


async def test_group_messages_are_ignored(app):
    h, _ = app
    await h.send("/profile", group=True)
    assert h.session.calls == []


async def test_allowlist_blocks_messages_and_callbacks(tmp_path):
    store = await Store(str(tmp_path / "restricted.db")).open()
    h = Harness(store, {1})
    try:
        await h.send("/profile", uid=2)
        await h.click("confirm:1", uid=2)
        assert "Доступ ограничен" in h.text
        assert await store.user(2) is None
    finally:
        await h.dp.storage.close()
        await h.dp.fsm.events_isolation.close()
        await h.bot.session.close()
        await store.close()


async def test_future_actual_rejected_plan_and_done_flow(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.send("/shift 10.01.2098 22:00 - 06:00")
    assert "ещё не завершена" in h.text
    assert not await store.shifts(1)
    await h.send("/plan 09.01.2026 22:00 - 06:00")
    shift = (await store.shifts(1))[0]
    await h.send("/summary")
    assert "Всего: 0 ч 00 мин" in h.text
    await h.send("/forecast")
    assert "Всего: 8 ч 00 мин" in h.text
    await h.send(f"/done {shift.id}")
    assert not (await store.shifts(1))[0].planned


async def test_callback_cannot_delete_other_users_shift(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.send("/shift 09.01.2026 22:00 - 06:00")
    sid = (await store.shifts(1))[0].id
    await h.click(f"confirm:{sid}", uid=2)
    assert len(await store.shifts(1)) == 1


async def test_navigation_during_profile_and_new_month_requires_setup(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.send("/profile")
    await h.send("Итог за месяц")
    assert "Оценка начислено" in h.text
    await h.send("/month 2026-02")
    await h.send("/summary")
    assert "Для 2026-02 ещё нет профиля" in h.text


def test_help_under_telegram_limit():
    assert len(HELP) <= 4096



async def test_calendar_template_preview_then_save_once(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.send("Календарь")
    assert "Выберите день" in h.text
    await h.click("day:2026-01-09")
    await h.click("tpl:2026-01-09:night")
    await h.click("quick:plan")
    assert "Проверьте часы" in h.text
    assert not await store.shifts(1)
    await h.click("quick:save")
    shifts = await store.shifts(1)
    assert len(shifts) == 1
    assert shifts[0].planned
    assert shifts[0].start.hour == 20 and shifts[0].end.hour == 8
    await h.click("quick:save")
    assert len(await store.shifts(1)) == 1
    assert "Выбор устарел" in h.text


async def test_calendar_custom_time_and_future_actual_rejected(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.click("tpl:2026-01-09:custom")
    await h.click("quick:fact")
    await h.send("04:30 - 16:15 | Поездная работа")
    shifts = await store.shifts(1)
    assert len(shifts) == 1
    assert shifts[0].start == datetime(2026, 1, 9, 4, 30)
    await store.save_profile(1, "2098-01", 3, Settings(rate="350", norm="168"))
    await h.click("tpl:2098-01-09:day")
    await h.click("quick:fact")
    await h.click("quick:save")
    assert len(await store.shifts(1)) == 1
    assert "ещё не завершена" in h.text


async def test_calendar_navigation_does_not_change_profile(app):
    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168"))
    await h.click("cal:2026-02")
    assert (await store.user(1))["active_month"] == "2026-01"
    await h.click("day:2026-02-01")
    assert "Смен пока нет" in h.text


async def test_backup_exports_only_owner_all_months_and_preserves_breaks(app):
    import json

    from depopulse.domain import parse_shift

    h, store = app
    await store.save_profile(1, "2026-01", 3, Settings(rate="350", norm="168", extra_holidays=["2026-01-09"]))
    await store.save_profile(1, "2026-02", 3, Settings(rate="360", norm="152"))
    await store.save_profile(2, "2026-01", 5, Settings(rate="900", norm="100"))
    await store.add(1, parse_shift("09.01.2026 20:00 - 08:00 | Ночная | перерыв 23:00-23:15 | перерыв 04:00-04:15", 2026))
    await store.add(2, parse_shift("09.01.2026 08:00 - 12:00", 2026))
    await h.send("/backup")
    doc = next(c.document for c in h.session.calls if isinstance(c, SendDocument))
    data = json.loads(doc.data)
    assert data["format"] == "depopulse" and data["version"] == 2
    assert set(data["profiles"]) == {"2026-01", "2026-02"}
    assert data["profiles"]["2026-01"]["extra_holidays"] == ["2026-01-09"]
    assert len(data["entries"]) == 1 and len(data["entries"][0]["breaks"]) == 2
    assert data["offset"] == 3
