import csv
import io
from decimal import Decimal as D

from .domain import Settings, Shift, Totals, count, hours, payroll, rest_warnings


def money(value) -> str:
    return f"{value:,.2f}".replace(",", " ") + " ₽"


def shift_line(shift: Shift) -> str:
    return (
        f"#{shift.id} · {'ПЛАН' if shift.planned else 'ФАКТ'} · "
        f"{shift.start:%d.%m.%Y %H:%M} → {shift.end:%d.%m.%Y %H:%M}\n"
        f"{shift.kind}"
    )


def summary(shifts: list[Shift], settings: Settings, month: str, forecast=False) -> str:
    chosen = shifts if forecast else [s for s in shifts if not s.planned]
    total = sum((count(s, month, settings) for s in chosen), Totals())
    pay = payroll(total, settings)
    delta = D(total.minutes) / 60 - D(settings.norm)
    header = "Прогноз по факту + введённому плану" if forecast else "Учтённые фактические смены"
    result = [
        f"DepoPulse · {month}\n{header}",
        f"{settings.depot} · {settings.role}",
        f"Всего: {hours(total.minutes)}\nНочные: {hours(total.night)}\nПраздничные: {hours(total.holiday)}",
        f"Ваша норма: {settings.norm} ч\n{'Сверх нормы' if delta >= 0 else 'До нормы'}: {abs(delta):.2f} ч",
        f"Тариф: {settings.rate} ₽/ч\nПо тарифу: {money(pay['base'])}",
        f"Ночные (+{settings.night_pct}%): {money(pay['night'])}",
        f"Праздничные (+{settings.holiday_pct}%): {money(pay['holiday'])}",
        f"Классность (+{settings.class_pct}%): {money(pay['class'])}",
        f"Зональная доплата (+{settings.zone_pct}%): {money(pay['zone'])}",
        f"Прочие начисления вручную: {money(pay['adjustment'])}",
        f"Оценка начислено: {money(pay['gross'])}",
        f"Оценка НДФЛ: {money(pay['tax'])}\nОценка на руки: {money(pay['net'])}",
    ]
    if settings.ytd is None:
        result.append("НДФЛ условный: база до месяца принята за 0 ₽. Уточните: /set ytd СУММА")
    else:
        result.append(f"Налоговая база до месяца: {settings.ytd} ₽ (введена вручную).")
    result.append(
        "НДФЛ: общая база резидента РФ, без вычетов и иных удержаний. Зональная доплата здесь не районный коэффициент Крайнего Севера."
    )
    result.append(
        "Сверх нормы ≠ подтверждённые сверхурочные: их доплата автоматически не включена. Согласованную сумму можно внести в /set adjustment."
    )
    if forecast:
        result.append(
            "Прогноз покрывает только внесённые смены; оставшиеся дни не экстраполируются. План становится фактом только через /done ID."
        )
    warnings = rest_warnings(chosen, settings, month)
    if warnings:
        result.append("Пороги пользователя (не проверка РТО):\n" + "\n".join(warnings[:6]))
        if len(warnings) > 6:
            result.append(f"Ещё предупреждений: {len(warnings) - 6}.")
    if D(settings.min_rest) == 0 and D(settings.max_shift) == 0:
        result.append("Пороги межсменного интервала и длины смены не заданы: /set min_rest и /set max_shift.")
    result.append("Личный учёт. Точный расчёт зависит от табеля и правил работодателя.")
    return "\n\n".join(result)


def safe_cell(value: str) -> str:
    # Prevent a user-defined work type from becoming an Excel formula.
    return (
        "'" + value
        if value.lstrip().startswith(("=", "+", "-", "@")) or value.startswith(("\t", "\r", "\n"))
        else value
    )


def export_csv(shifts: list[Shift], settings: Settings, month: str) -> bytes:
    stream = io.StringIO(newline="")
    writer = csv.writer(stream, delimiter=";")
    writer.writerow(
        [
            "ID",
            "Статус",
            "Явка",
            "Сдача",
            "Тип работы",
            "Неоплачиваемые перерывы",
            "Месяц среза",
            "Оплачиваемые минуты",
            "Ночные минуты",
            "Праздничные минуты",
        ]
    )
    for shift in shifts:
        total = count(shift, month, settings)
        writer.writerow(
            [
                shift.id,
                "План" if shift.planned else "Факт",
                shift.start.isoformat(" "),
                shift.end.isoformat(" "),
                safe_cell(shift.kind),
                ", ".join(f"{a:%d.%m %H:%M}–{b:%d.%m %H:%M}" for a, b in shift.breaks),
                month,
                total.minutes,
                total.night,
                total.holiday,
            ]
        )
    return stream.getvalue().encode("utf-8-sig")
