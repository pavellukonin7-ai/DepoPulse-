"""Telegram calendar: presentation only; storage/accounting stay in existing modules."""

import calendar
from datetime import date

from aiogram.types import InlineKeyboardButton as Button
from aiogram.types import InlineKeyboardMarkup

from .domain import month_bounds

MONTHS = (
    "",
    "Январь",
    "Февраль",
    "Март",
    "Апрель",
    "Май",
    "Июнь",
    "Июль",
    "Август",
    "Сентябрь",
    "Октябрь",
    "Ноябрь",
    "Декабрь",
)
TEMPLATES = {
    "day": ("Дневная", "08:00 - 20:00 | Дневная"),
    "night": ("Ночная", "20:00 - 08:00 | Ночная"),
    "window": ("Окно", "08:00 - 12:00 | Окно"),
}


def adjacent(month: str, step: int) -> str:
    begin, _ = month_bounds(month)
    n = begin.year * 12 + begin.month - 1 + step
    result = f"{n // 12:04}-{n % 12 + 1:02}"
    month_bounds(result)
    return result


def calendar_markup(month: str, shifts, today: date) -> InlineKeyboardMarkup:
    begin, _ = month_bounds(month)
    marked = {s.start.date() for s in shifts}
    rows = []
    nav = []
    if month > "2025-01":
        nav.append(Button(text="‹", callback_data=f"cal:{adjacent(month, -1)}"))
    nav.append(Button(text=f"{MONTHS[begin.month]} {begin.year}", callback_data="cal:noop"))
    if month < "2098-12":
        nav.append(Button(text="›", callback_data=f"cal:{adjacent(month, 1)}"))
    rows.append(nav)
    rows.append([Button(text=t, callback_data="cal:noop") for t in ("Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс")])
    for week in calendar.Calendar().monthdayscalendar(begin.year, begin.month):
        row = []
        for day in week:
            if not day:
                row.append(Button(text="·", callback_data="cal:noop"))
                continue
            d = date(begin.year, begin.month, day)
            label = f"[{day}]" if d == today else str(day)
            if d in marked:
                label += " •"
            row.append(Button(text=label, callback_data=f"day:{d.isoformat()}"))
        rows.append(row)
    rows.append([Button(text="Сегодня", callback_data=f"day:{today.isoformat()}")])
    return InlineKeyboardMarkup(inline_keyboard=rows)


def template_markup(day: date) -> InlineKeyboardMarkup:
    key = day.isoformat()
    return InlineKeyboardMarkup(
        inline_keyboard=[
            [Button(text="Дневная · 08–20", callback_data=f"tpl:{key}:day")],
            [Button(text="Ночная · 20–08", callback_data=f"tpl:{key}:night")],
            [Button(text="Окно · 08–12", callback_data=f"tpl:{key}:window")],
            [Button(text="Свои часы", callback_data=f"tpl:{key}:custom")],
            [Button(text="Календарь", callback_data=f"cal:{key[:7]}")],
        ]
    )
