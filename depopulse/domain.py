"""Minute-accurate accounting; no Telegram or storage dependencies.

All datetimes use the user's fixed accounting clock (not server time).
Intervals are half open: [start, end). Decimal is used for money.
"""

import re
from dataclasses import asdict, dataclass, field
from datetime import date, datetime, time, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

D = Decimal
ZERO = D(0)
CENT = D("0.01")
FEDERAL = {(1, n) for n in range(1, 9)} | {(2, 23), (3, 8), (5, 1), (5, 9), (6, 12), (11, 4)}


def number(text: str, low: str = "0", high: str = "10000000") -> Decimal:
    try:
        value = D(text.strip().replace(",", "."))
        if not value.is_finite() or not D(low) <= value <= D(high):
            raise ValueError
        if value.as_tuple().exponent < -2:
            raise ValueError
        return value
    except (InvalidOperation, ValueError):
        raise ValueError(f"Введите число от {low} до {high}, не более 2 знаков после запятой.") from None


def month_bounds(month: str) -> tuple[datetime, datetime]:
    if not re.fullmatch(r"\d{4}-\d{2}", month):
        raise ValueError("Месяц: ГГГГ-ММ, например 2026-12.")
    try:
        start = datetime.strptime(month, "%Y-%m")
        if not 2025 <= start.year <= 2098:
            raise ValueError
        end = (start.replace(day=28) + timedelta(days=4)).replace(day=1)
        return start, end
    except ValueError:
        raise ValueError("Неверный месяц. Допустимы 2025–2098 годы.") from None


def clock_now(offset: int) -> datetime:
    return datetime.now(timezone(timedelta(hours=offset))).replace(tzinfo=None)


@dataclass
class Settings:
    depot: str = ""
    role: str = ""
    rate: str = "0"
    norm: str = "0"
    class_pct: str = "0"
    zone_pct: str = "0"
    night_pct: str = "40"
    holiday_pct: str = "100"
    ytd: str | None = None
    adjustment: str = "0"
    min_rest: str = "0"
    max_shift: str = "0"
    extra_holidays: list[str] = field(default_factory=list)
    excluded_holidays: list[str] = field(default_factory=list)

    def holiday(self, day: date) -> bool:
        key = day.isoformat()
        return key not in self.excluded_holidays and ((day.month, day.day) in FEDERAL or key in self.extra_holidays)

    def to_dict(self) -> dict:
        return asdict(self)


def set_setting(settings: Settings, key: str, value: str, month: str) -> Settings:
    limits = {
        "rate": ("0.01", "100000"),
        "norm": ("0", "744"),
        "class_pct": ("0", "300"),
        "zone_pct": ("0", "300"),
        "night_pct": ("0", "300"),
        "holiday_pct": ("0", "300"),
        "ytd": ("0", "1000000000"),
        "adjustment": ("0", "10000000"),
        "min_rest": ("0", "168"),
        "max_shift": ("0", "24"),
    }
    data = settings.to_dict()
    if key in limits:
        data[key] = str(number(value, *limits[key]))
    elif key in {"extra_holidays", "excluded_holidays"}:
        values = [] if value.strip() == "-" else value.split(",")
        try:
            values = sorted({date.fromisoformat(v.strip()).isoformat() for v in values})
            if any(not v.startswith(month + "-") for v in values):
                raise ValueError
        except ValueError:
            raise ValueError("Укажите даты выбранного месяца через запятую: ГГГГ-ММ-ДД. Очистить: -") from None
        data[key] = values
    else:
        raise ValueError("Неизвестный параметр. Список: /help")
    return Settings(**data)


@dataclass(frozen=True)
class Shift:
    start: datetime
    end: datetime
    kind: str = "Поездная работа"
    breaks: tuple[tuple[datetime, datetime], ...] = ()
    planned: bool = False
    id: int = 0

    def __post_init__(self):
        if self.start.tzinfo or self.end.tzinfo:
            raise ValueError("Смена должна быть в едином местном времени учёта.")
        if not timedelta(0) < self.end - self.start <= timedelta(hours=24):
            raise ValueError("Длительность смены должна быть больше 0 и не больше 24 часов.")
        if self.start.second or self.end.second or self.start.microsecond or self.end.microsecond:
            raise ValueError("Время смены задаётся с точностью до минуты.")
        last_end = self.start
        for start, end in self.breaks:
            if start < last_end or end <= start or end > self.end:
                raise ValueError("Перерывы должны быть внутри смены, по порядку, без пересечений.")
            last_end = end
        if sum((end - start for start, end in self.breaks), timedelta()) >= self.end - self.start:
            raise ValueError("Перерывы не могут занимать всю смену.")

    def paid_segments(self):
        cursor = self.start
        for start, end in self.breaks:
            if start > cursor:
                yield cursor, start
            cursor = end
        if cursor < self.end:
            yield cursor, self.end


SHIFT_RE = re.compile(
    r"^(\d{2}\.\d{2}(?:\.\d{4})?)\s+(\d{2}:\d{2})\s*[-–—]\s*"
    r"(?:(\d{2}\.\d{2}\.\d{4})\s+)?(\d{2}:\d{2})$"
)


def parse_shift(text: str, year: int, planned: bool = False) -> Shift:
    parts = [p.strip() for p in text.split("|")]
    match = SHIFT_RE.fullmatch(parts[0])
    if not match:
        raise ValueError("Формат: 12.12.2026 22:00 - 06:00 | Грузовой")
    day, begin, end_day, finish = match.groups()
    if len(day) == 5:
        day += f".{year}"
    try:
        start = datetime.strptime(f"{day} {begin}", "%d.%m.%Y %H:%M")
        end = datetime.strptime(f"{end_day or day} {finish}", "%d.%m.%Y %H:%M")
        if end_day is None and end < start:
            end += timedelta(days=1)
        if not 2025 <= start.year <= 2098:
            raise ValueError
    except ValueError:
        raise ValueError("Проверьте дату и время; допустимы 2025–2098 годы.") from None
    kind = "Поездная работа"
    breaks = []
    got_kind = False
    for part in parts[1:]:
        if part.lower().startswith("перерыв "):
            try:
                clocks = re.split(r"\s*[-–—]\s*", part[8:].strip())
                if len(clocks) != 2 or any(not re.fullmatch(r"\d{2}:\d{2}", c) for c in clocks):
                    raise ValueError
                left, right = [datetime.combine(start.date(), time.fromisoformat(c)) for c in clocks]
                if left < start:
                    left += timedelta(days=1)
                if right <= left:
                    right += timedelta(days=1)
                breaks.append((left, right))
            except ValueError:
                raise ValueError("Перерыв: | перерыв 01:00-01:30") from None
        elif part and not got_kind and len(part) <= 80:
            kind, got_kind = part, True
        else:
            raise ValueError("После | укажите один тип работы и, при необходимости, перерывы.")
    return Shift(start, end, kind, tuple(sorted(breaks)), planned)


@dataclass(frozen=True)
class Totals:
    minutes: int = 0
    night: int = 0
    holiday: int = 0

    def __add__(self, other):
        return Totals(self.minutes + other.minutes, self.night + other.night, self.holiday + other.holiday)


def count(shift: Shift, month: str, settings: Settings) -> Totals:
    begin, finish = month_bounds(month)
    total = night = holiday = 0
    for left, right in shift.paid_segments():
        cursor, right = max(left, begin), min(right, finish)
        while cursor < right:
            # At most 1440 iterations per shift; easy to audit exact minute boundaries.
            total += 1
            night += cursor.hour >= 22 or cursor.hour < 6
            holiday += settings.holiday(cursor.date())
            cursor += timedelta(minutes=1)
    return Totals(total, night, holiday)


def rub(value: Decimal) -> Decimal:
    return value.quantize(CENT, rounding=ROUND_HALF_UP)


def annual_tax(base: Decimal) -> Decimal:
    if not base.is_finite() or base < 0:
        raise ValueError("Налоговая база не может быть отрицательной.")
    result, previous = ZERO, ZERO
    for ceiling, rate in [
        (D(2400000), D(".13")),
        (D(5000000), D(".15")),
        (D(20000000), D(".18")),
        (D(50000000), D(".20")),
        (D("Infinity"), D(".22")),
    ]:
        part = max(ZERO, min(base, ceiling) - previous)
        result += part * rate
        previous = ceiling
    return result.quantize(D(1), rounding=ROUND_HALF_UP)


def payroll(total: Totals, settings: Settings) -> dict[str, Decimal]:
    rate, hours = D(settings.rate), D(total.minutes) / 60
    base = rub(hours * rate)
    components = {
        "base": base,
        "night": rub(D(total.night) / 60 * rate * D(settings.night_pct) / 100),
        "holiday": rub(D(total.holiday) / 60 * rate * D(settings.holiday_pct) / 100),
        "class": rub(hours * rate * D(settings.class_pct) / 100),
        "zone": rub(hours * rate * D(settings.zone_pct) / 100),
        "adjustment": rub(D(settings.adjustment)),
    }
    gross = sum(components.values(), ZERO)
    ytd = D(settings.ytd or "0")
    tax = annual_tax(ytd + gross) - annual_tax(ytd)
    return {**components, "gross": gross, "tax": tax, "net": gross - tax}


def hours(minutes: int) -> str:
    return f"{minutes // 60} ч {minutes % 60:02d} мин"


def rest_warnings(shifts: list[Shift], settings: Settings, month: str) -> list[str]:
    start, end = month_bounds(month)
    ordered = sorted(shifts, key=lambda x: x.start)
    result = []
    for i, shift in enumerate(ordered):
        if not (shift.start < end and shift.end > start):
            continue
        label = f"#{shift.id} {shift.start:%d.%m %H:%M}"
        if D(settings.max_shift) and D(str((shift.end - shift.start).total_seconds())) / 3600 > D(settings.max_shift):
            result.append(f"{label}: явка–сдача больше вашего порога {settings.max_shift} ч.")
        if i:
            gap = D(str((shift.start - ordered[i - 1].end).total_seconds())) / 3600
            if gap < D(settings.min_rest):
                result.append(f"{label}: межсменный интервал {gap:.2f} ч, ваш порог {settings.min_rest} ч.")
    return result
