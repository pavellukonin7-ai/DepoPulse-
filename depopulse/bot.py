import asyncio
import logging
import os
import re
from datetime import timedelta
from pathlib import Path

from aiogram import BaseMiddleware, Bot, Dispatcher, F, Router
from aiogram.filters import Command, CommandObject, StateFilter
from aiogram.fsm.context import FSMContext
from aiogram.fsm.state import State, StatesGroup
from aiogram.fsm.storage.memory import MemoryStorage, SimpleEventIsolation
from aiogram.types import (
    BotCommand,
    BufferedInputFile,
    CallbackQuery,
    InlineKeyboardButton,
    InlineKeyboardMarkup,
    KeyboardButton,
    Message,
    ReplyKeyboardMarkup,
)
from dotenv import load_dotenv

from .domain import Settings, clock_now, count, hours, number, parse_shift, set_setting
from .reports import export_csv, shift_line, summary
from .store import Store

MENU = ReplyKeyboardMarkup(
    keyboard=[
        [KeyboardButton(text="Добавить смену"), KeyboardButton(text="Итог за месяц")],
        [KeyboardButton(text="Список смен"), KeyboardButton(text="Прогноз")],
        [KeyboardButton(text="Профиль"), KeyboardButton(text="Экспорт CSV")],
        [KeyboardButton(text="Помощь"), KeyboardButton(text="Отмена")],
    ],
    resize_keyboard=True,
)
FORM_TEXT = F.text & ~F.text.startswith("/") & ~F.text.in_({button.text for row in MENU.keyboard for button in row})

SHIFT_HELP = (
    "Введите явку и сдачу:\n12.12.2026 22:00 - 06:00 | Грузовой\n\n"
    "Без года используется год выбранного месяца. Если сдача раньше явки — это следующий день. "
    "При одинаковом времени укажите дату сдачи явно.\n"
    "Неоплачиваемый перерыв: | перерыв 01:00-01:30\n"
    "Например: 12.12 22:00 - 06:00 | Окно | перерыв 01:00-01:30\n"
    "Все часы — в едином времени учёта профиля. /cancel — отменить."
)

HELP = (
    "DepoPulse — калькулятор явок и переработок\n\n"
    "/profile — создать/изменить профиль выбранного месяца\n"
    "/month ГГГГ-ММ — выбрать месяц\n"
    "/shift ДД.ММ.ГГГГ ЧЧ:ММ - ЧЧ:ММ | Тип — факт\n"
    "/plan ДД.ММ.ГГГГ ЧЧ:ММ - ЧЧ:ММ | Тип — план\n"
    "/done ID — завершённый план сделать фактом\n"
    "/list — список смен с удалением по подтверждению\n"
    "/delete ID — удалить свою смену по подтверждению\n"
    "/summary — итог по факту\n/forecast — факт + введённый план\n/export — CSV\n/cancel — отмена ввода\n\n"
    "Расширенные настройки (для выбранного месяца):\n"
    "/set rate 350 — тариф ₽/ч\n/set norm 168 — ваша норма, без автокалендаря\n"
    "/set class_pct 10 — классность, % от тарифной оплаты\n"
    "/set zone_pct 15 — зональная доплата, % от тарифной оплаты\n"
    "/set night_pct 40 — ночная доплата, % тарифа\n"
    "/set holiday_pct 100 — доплата за праздник, % тарифа\n"
    "/set ytd 1200000 — налоговая база с начала года ДО этого месяца\n"
    "/set adjustment 2500 — общая сумма прочих начислений за месяц, ₽ (не добавляется повторно)\n"
    "/set min_rest 16 — ваш порог межсменного интервала, ч\n"
    "/set max_shift 12 — ваш порог явка–сдача, ч; 0 отключает соответствующий порог\n"
    "/set extra_holidays 2026-12-25 — дополнительные даты; список через запятую\n"
    "/set excluded_holidays 2026-01-01 — исключить дату из повышенной оплаты (например, отгул); очистить список: -\n\n"
    "40% — стартовая настройка, проверьте договор. Праздники РФ учитываются по датам, "
    "обычные и перенесённые выходные автоматически праздниками не считаются. "
    "Индивидуальные выходные добавляйте в extra_holidays. Неоплачиваемые перерывы исключаются. "
    "Окна — тип работы с обычным тарифом. Пороги — личные напоминания, полной проверки РТО нет. "
    "Месячный баланс не определяет оплату сверхурочных за учётный период.\n\n"
    "Данные хранятся у владельца бота, доступны в интерфейсе только вам. Не передавайте "
    "персональные данные коллег. Для нового месяца создаётся отдельный профиль. "
    "Тарифы и нормы прошлых месяцев сохраняются."
)


class Form(StatesGroup):
    depot = State()
    role = State()
    rate = State()
    norm = State()
    class_pct = State()
    zone_pct = State()
    offset = State()
    shift = State()


class Access(BaseMiddleware):
    def __init__(self, allowed: set[int]):
        self.allowed = allowed

    async def __call__(self, handler, event, data):
        user = data.get("event_from_user")
        if not user or (self.allowed and user.id not in self.allowed):
            if isinstance(event, CallbackQuery):
                await event.answer("Доступ ограничен владельцем бота.", show_alert=True)
            elif isinstance(event, Message) and event.chat.type == "private":
                await event.answer("Доступ ограничен владельцем бота.")
            return None
        return await handler(event, data)


async def context(store: Store, uid: int):
    user = await store.user(uid)
    if not user:
        raise ValueError("Сначала заполните /profile.")
    settings = await store.settings(uid, user["active_month"])
    if not settings:
        raise ValueError(f"Для {user['active_month']} ещё нет профиля. Заполните /profile.")
    return user, settings


def make_router(store: Store, allowed: set[int] | None = None) -> Router:
    router = Router()
    router.message.filter(F.chat.type == "private")
    router.callback_query.filter(F.message.chat.type == "private")
    router.message.outer_middleware(Access(allowed or set()))
    router.callback_query.outer_middleware(Access(allowed or set()))

    @router.message(Command("start", "cancel"))
    @router.message(F.text == "Отмена")
    async def start(message: Message, state: FSMContext):
        await state.clear()
        user = await store.user(message.from_user.id)
        await message.answer(
            "DepoPulse · учёт смен\n"
            + (
                f"Выбран месяц: {user['active_month']}. /month ГГГГ-ММ — сменить."
                if user
                else "Начните с кнопки «Профиль»."
            ),
            reply_markup=MENU,
        )

    @router.message(Command("help"))
    @router.message(F.text == "Помощь")
    async def help_handler(message: Message, state: FSMContext):
        await state.clear()
        await message.answer(HELP, reply_markup=MENU)

    @router.message(Command("month"))
    async def choose_month(message: Message, state: FSMContext, command: CommandObject):
        await state.clear()
        if not command.args:
            user = await store.user(message.from_user.id)
            await message.answer(
                f"Выбран: {user['active_month'] if user else 'профиль ещё не создан'}. Пример: /month 2026-12"
            )
            return
        if not await store.user(message.from_user.id):
            raise ValueError("Сначала заполните /profile.")
        month = command.args.strip()
        await store.select_month(message.from_user.id, month)
        configured = await store.settings(message.from_user.id, month)
        await message.answer(
            f"Выбран {month}. "
            + ("Настройки месяца сохранены." if configured else "Создайте настройки месяца: /profile."),
            reply_markup=MENU,
        )

    @router.message(Command("profile"))
    @router.message(F.text == "Профиль")
    async def profile(message: Message, state: FSMContext):
        await state.clear()
        user = await store.user(message.from_user.id)
        month = user["active_month"] if user else clock_now(3).strftime("%Y-%m")
        old = await store.settings(message.from_user.id, month)
        await state.update_data(month=month, existing=bool(user), old=old.to_dict() if old else {})
        await state.set_state(Form.depot)
        await message.answer(
            f"Профиль {month} · шаг 1/7\nНазвание депо (до 100 символов). /cancel — отменить.", reply_markup=MENU
        )

    @router.message(Form.depot, FORM_TEXT)
    async def depot(message: Message, state: FSMContext):
        value = message.text.strip()
        if not 1 <= len(value) <= 100:
            raise ValueError("Название депо: от 1 до 100 символов.")
        await state.update_data(depot=value)
        await state.set_state(Form.role)
        await message.answer("Шаг 2/7 · должность: машинист / помощник машиниста.")

    @router.message(Form.role, FORM_TEXT)
    async def role(message: Message, state: FSMContext):
        value = message.text.strip().lower()
        roles = {"машинист": "Машинист", "помощник": "Помощник машиниста", "помощник машиниста": "Помощник машиниста"}
        if value not in roles:
            raise ValueError("Введите: машинист или помощник машиниста.")
        await state.update_data(role=roles[value])
        await state.set_state(Form.rate)
        await message.answer("Шаг 3/7 · часовая ставка в рублях, например 350,50.")

    @router.message(Form.rate, FORM_TEXT)
    async def rate(message: Message, state: FSMContext):
        value = str(number(message.text, "0.01", "100000"))
        await state.update_data(rate=value)
        await state.set_state(Form.norm)
        await message.answer(
            "Шаг 4/7 · ваша норма часов на выбранный месяц. Возьмите её из графика/табеля; отпуск и больничные могут её менять."
        )

    @router.message(Form.norm, FORM_TEXT)
    async def norm(message: Message, state: FSMContext):
        value = str(number(message.text, "0", "744"))
        await state.update_data(norm=value)
        await state.set_state(Form.class_pct)
        await message.answer("Шаг 5/7 · доплата за классность, % от тарифной оплаты. Если нет — 0.")

    @router.message(Form.class_pct, FORM_TEXT)
    async def class_pct(message: Message, state: FSMContext):
        value = str(number(message.text, "0", "300"))
        await state.update_data(class_pct=value)
        await state.set_state(Form.zone_pct)
        await message.answer(
            "Шаг 6/7 · зональная доплата, % от тарифной оплаты. Если нет — 0. Северные районные коэффициенты этим полем не моделируются."
        )

    @router.message(Form.zone_pct, FORM_TEXT)
    async def zone_pct(message: Message, state: FSMContext):
        value = str(number(message.text, "0", "300"))
        await state.update_data(zone_pct=value)
        await state.set_state(Form.offset)
        user = await store.user(message.from_user.id)
        await message.answer(
            "Шаг 7/7 · единое время учёта: целый сдвиг UTC от 2 до 12. Москва — 3, Екатеринбург — 5, Владивосток — 10. "
            "Используйте часы вашего табеля и вводите все явки/сдачи в них."
            + (f" Текущий сдвиг: {user['offset']}; после добавления смен он закреплён." if user else "")
        )

    @router.message(Form.offset, FORM_TEXT)
    async def offset(message: Message, state: FSMContext):
        text = message.text.strip()
        if not re.fullmatch(r"\+?\d{1,2}", text) or not 2 <= int(text) <= 12:
            raise ValueError("Введите целый UTC-сдвиг от 2 до 12, например 3.")
        data = await state.get_data()
        utc = int(text)
        month = data["month"] if data["existing"] else clock_now(utc).strftime("%Y-%m")
        settings = Settings(**data["old"])
        for key in ("depot", "role", "rate", "norm", "class_pct", "zone_pct"):
            setattr(settings, key, data[key])
        await store.save_profile(message.from_user.id, month, utc, settings)
        await state.clear()
        await message.answer(
            f"Профиль {month} сохранён. Время учёта: UTC+{utc}.\nНочные: +{settings.night_pct}%, праздничные: +{settings.holiday_pct}%.\n"
            "Добавьте смену или уточните настройки через /set. Для точного прогрессивного НДФЛ задайте /set ytd — базу до этого месяца.",
            reply_markup=MENU,
        )

    @router.message(Command("shift", "plan"))
    @router.message(F.text == "Добавить смену")
    async def add_start(message: Message, state: FSMContext, command: CommandObject | None = None):
        await state.clear()
        user, settings = await context(store, message.from_user.id)
        planned = bool(command and command.command == "plan")
        if command and command.args:
            await save_shift(message, command.args, user, settings, planned)
        else:
            await state.update_data(planned=planned)
            await state.set_state(Form.shift)
            await message.answer(("Плановая смена\n" if planned else "Фактическая смена\n") + SHIFT_HELP)

    async def save_shift(message: Message, text: str, user: dict, settings: Settings, planned: bool):
        if len(text) > 600:
            raise ValueError("Запись слишком длинная; максимум 600 символов.")
        shift = parse_shift(text, int(user["active_month"][:4]), planned)
        if not planned and shift.end > clock_now(user["offset"]):
            raise ValueError("Эта смена ещё не завершена. Добавьте её как /plan или исправьте дату.")
        shift = await store.add(message.from_user.id, shift)
        months = sorted({shift.start.strftime("%Y-%m"), (shift.end - timedelta(minutes=1)).strftime("%Y-%m")})
        total = count(shift, user["active_month"], settings)
        note = ""
        if user["active_month"] not in months:
            note = "\nСмена относится к другому месяцу. Выберите его через /month."
        elif len(months) > 1:
            note = "\nСмена разделена между месяцами; для второго месяца задайте отдельный /profile."
        await message.answer(
            shift_line(shift)
            + f"\nВ срезе {user['active_month']}: {hours(total.minutes)}, ночные {hours(total.night)}, праздничные {hours(total.holiday)}."
            + note,
            reply_markup=MENU,
        )

    @router.message(Form.shift, FORM_TEXT)
    async def shift_input(message: Message, state: FSMContext):
        user, settings = await context(store, message.from_user.id)
        data = await state.get_data()
        await save_shift(message, message.text, user, settings, data.get("planned", False))
        await state.clear()

    @router.message(Command("set"))
    async def settings_handler(message: Message, state: FSMContext, command: CommandObject):
        await state.clear()
        user, settings = await context(store, message.from_user.id)
        if not command.args or len(command.args.split(maxsplit=1)) != 2:
            raise ValueError("Пример: /set night_pct 40. Все параметры: /help")
        key, value = command.args.split(maxsplit=1)
        settings = set_setting(settings, key, value, user["active_month"])
        await store.save_profile(message.from_user.id, user["active_month"], user["offset"], settings)
        await message.answer(
            f"Настройка {key} обновлена для {user['active_month']}. Итоги месяца пересчитаны по новым настройкам."
        )

    @router.message(Command("summary", "forecast"))
    @router.message(F.text.in_({"Итог за месяц", "Прогноз"}))
    async def report(message: Message, state: FSMContext, command: CommandObject | None = None):
        await state.clear()
        user, settings = await context(store, message.from_user.id)
        forecast = message.text == "Прогноз" or bool(command and command.command == "forecast")
        shifts = await store.shifts(message.from_user.id)
        await message.answer(summary(shifts, settings, user["active_month"], forecast), reply_markup=MENU)

    async def show_list(target: Message, uid: int, month: str, page: int):
        shifts = await store.shifts(uid, month)
        pages = max(1, (len(shifts) + 7) // 8)
        page = min(max(0, page), pages - 1)
        shown = shifts[page * 8 : (page + 1) * 8]
        lines = [f"Смены {month} · {page + 1}/{pages}"] + [shift_line(s) for s in shown]
        if not shown:
            lines.append("Пока нет смен. Нажмите «Добавить смену».")
        rows = [[InlineKeyboardButton(text=f"Удалить #{s.id}", callback_data=f"del:{s.id}")] for s in shown]
        nav = []
        if page:
            nav.append(InlineKeyboardButton(text="← Назад", callback_data=f"list:{month}:{page - 1}"))
        if page + 1 < pages:
            nav.append(InlineKeyboardButton(text="Далее →", callback_data=f"list:{month}:{page + 1}"))
        if nav:
            rows.append(nav)
        await target.answer(
            "\n\n".join(lines), reply_markup=InlineKeyboardMarkup(inline_keyboard=rows) if rows else MENU
        )

    @router.message(Command("list"))
    @router.message(F.text == "Список смен")
    async def list_handler(message: Message, state: FSMContext):
        await state.clear()
        user, _ = await context(store, message.from_user.id)
        await show_list(message, message.from_user.id, user["active_month"], 0)

    @router.callback_query(F.data.startswith("list:"))
    async def list_page(callback: CallbackQuery):
        _, month, page = callback.data.split(":")
        await callback.answer()
        await show_list(callback.message, callback.from_user.id, month, int(page))

    async def deletion_prompt(target: Message, uid: int, sid: int):
        found = next((s for s in await store.shifts(uid) if s.id == sid), None)
        if not found:
            raise ValueError("Смена не найдена в ваших записях.")
        await target.answer(
            "Удалить запись?\n" + shift_line(found),
            reply_markup=InlineKeyboardMarkup(
                inline_keyboard=[
                    [
                        InlineKeyboardButton(text="Да, удалить", callback_data=f"confirm:{sid}"),
                        InlineKeyboardButton(text="Сохранить", callback_data="keep"),
                    ]
                ]
            ),
        )

    @router.message(Command("delete"))
    async def delete_handler(message: Message, state: FSMContext, command: CommandObject):
        await state.clear()
        if not command.args or not command.args.strip().isdigit():
            raise ValueError("Укажите ID смены из /list: /delete 12")
        await deletion_prompt(message, message.from_user.id, int(command.args.strip()))

    @router.callback_query(F.data.startswith("del:"))
    async def ask_delete(callback: CallbackQuery):
        await callback.answer()
        await deletion_prompt(callback.message, callback.from_user.id, int(callback.data.split(":")[1]))

    @router.callback_query(F.data.startswith("confirm:"))
    async def confirm_delete(callback: CallbackQuery):
        deleted = await store.delete(callback.from_user.id, int(callback.data.split(":")[1]))
        await callback.answer("Удалено." if deleted else "Уже удалено или не найдено.")
        await callback.message.edit_text("Запись удалена." if deleted else "Запись не найдена.")

    @router.callback_query(F.data == "keep")
    async def keep(callback: CallbackQuery):
        await callback.answer("Запись сохранена.")
        await callback.message.edit_text("Удаление отменено.")

    @router.message(Command("done"))
    async def done_handler(message: Message, state: FSMContext, command: CommandObject):
        await state.clear()
        user, _ = await context(store, message.from_user.id)
        if not command.args or not command.args.strip().isdigit():
            raise ValueError("Укажите ID: /done 12. Меняется только завершённая плановая смена.")
        changed = await store.done(message.from_user.id, int(command.args.strip()), clock_now(user["offset"]))
        await message.answer(
            "Смена переведена в факт." if changed else "План не найден, уже учтён или ещё не завершён."
        )

    @router.message(Command("export"))
    @router.message(F.text == "Экспорт CSV")
    async def export(message: Message, state: FSMContext):
        await state.clear()
        user, settings = await context(store, message.from_user.id)
        shifts = await store.shifts(message.from_user.id, user["active_month"])
        data = export_csv(shifts, settings, user["active_month"])
        await message.answer_document(
            BufferedInputFile(data, filename=f"DepoPulse_{user['active_month']}.csv"),
            caption="Факт и план отмечены отдельно. Минуты приведены только за выбранный месяц.",
        )

    @router.message(StateFilter(None))
    async def unknown(message: Message):
        await message.answer("Выберите кнопку меню или /help.", reply_markup=MENU)

    @router.message()
    async def wrong_form_input(message: Message):
        await message.answer("Ожидается текст для текущего шага. /cancel — отменить ввод.")

    @router.error()
    async def on_error(event):
        if isinstance(event.exception, ValueError):
            text = str(event.exception)
        else:
            # Avoid logging Telegram updates, profile fields, token-bearing URLs or raw exception messages.
            logging.getLogger(__name__).error("Handler failed: %s", type(event.exception).__name__)
            text = "Не удалось выполнить действие. Повторите /start. Если ошибка повторится, сообщите владельцу бота."
        if event.update.message:
            await event.update.message.answer(text)
        elif event.update.callback_query:
            await event.update.callback_query.answer(text[:180], show_alert=True)
        return True

    return router


async def main():
    load_dotenv()
    token = os.environ.get("BOT_TOKEN", "").strip()
    if not token or token == "PASTE_TOKEN_HERE":
        raise SystemExit("Задайте BOT_TOKEN в .env. Получите токен у @BotFather; не отправляйте его в чат.")
    raw_ids = os.environ.get("ALLOWED_USER_IDS", "").strip()
    try:
        allowed = {int(v.strip()) for v in raw_ids.split(",") if v.strip()}
        if any(v <= 0 for v in allowed):
            raise ValueError
    except ValueError:
        raise SystemExit("ALLOWED_USER_IDS: положительные Telegram ID через запятую.") from None
    path = os.environ.get("DATABASE_PATH", "data/depopulse.db")
    os.umask(0o077)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    bot = Bot(token)
    store = Store(path)
    dispatcher = Dispatcher(storage=MemoryStorage(), events_isolation=SimpleEventIsolation())
    try:
        await store.open()
        dispatcher.include_router(make_router(store, allowed))
        await bot.set_my_commands(
            [
                BotCommand(command=c, description=d)
                for c, d in [
                    ("start", "Главное меню"),
                    ("profile", "Профиль месяца"),
                    ("shift", "Добавить смену"),
                    ("summary", "Итог месяца"),
                    ("plan", "Плановая смена"),
                    ("forecast", "Прогноз по плану"),
                    ("list", "Список смен"),
                    ("month", "Выбрать месяц"),
                    ("export", "Экспорт CSV"),
                    ("help", "Настройки и помощь"),
                    ("cancel", "Отмена ввода"),
                ]
            ]
        )
        logging.getLogger(__name__).info("DepoPulse started; access=%s", "restricted" if allowed else "public")
        await dispatcher.start_polling(bot, allowed_updates=dispatcher.resolve_used_update_types())
    finally:
        await dispatcher.storage.close()
        await bot.session.close()
        if hasattr(store, "db"):
            await store.close()


def run():
    logging.basicConfig(level=logging.WARNING, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    logging.getLogger("depopulse").setLevel(logging.INFO)
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
    except Exception as exc:
        raise SystemExit(
            f"Запуск не выполнен ({type(exc).__name__}). Проверьте конфигурацию и доступ к Telegram."
        ) from None


if __name__ == "__main__":
    run()
