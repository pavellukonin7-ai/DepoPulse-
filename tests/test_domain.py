from datetime import datetime
from decimal import Decimal as D

import pytest

from depopulse.domain import (
    Settings,
    Totals,
    annual_tax,
    count,
    month_bounds,
    number,
    parse_shift,
    payroll,
    rest_warnings,
    set_setting,
)
from depopulse.reports import export_csv, summary


@pytest.mark.parametrize(
    "text,month,expected",
    [
        ("12.12 04:30 - 16:15", "2026-12", (705, 90, 0)),
        ("12.12 06:00 - 22:00", "2026-12", (960, 0, 0)),
        ("12.12 22:00 - 06:00", "2026-12", (480, 480, 0)),
        ("12.12 21:59 - 22:01", "2026-12", (2, 1, 0)),
        ("12.12 05:59 - 06:01", "2026-12", (2, 1, 0)),
        ("31.12 22:00 - 06:00", "2026-12", (120, 120, 0)),
        ("31.12.2026 22:00 - 06:00", "2027-01", (360, 360, 360)),
        ("31.01 22:00 - 06:00", "2026-01", (120, 120, 0)),
        ("31.01.2026 22:00 - 06:00", "2026-02", (360, 360, 0)),
        ("08.05 22:00 - 06:00", "2026-05", (480, 480, 360)),
        ("09.05 22:00 - 06:00", "2026-05", (480, 480, 120)),
        ("12.12 22:00 - 06:00 | Окно | перерыв 01:00-01:30", "2026-12", (450, 450, 0)),
        ("08.05 22:00 - 06:00 | перерыв 23:30-00:30", "2026-05", (420, 420, 330)),
        ("12.12 04:30 - 16:15 | перерыв 12:00-12:30", "2026-12", (675, 90, 0)),
        ("12.12 06:00 - 13.12.2026 06:00", "2026-12", (1440, 480, 0)),
        ("29.02.2028 22:00 - 06:00", "2028-03", (360, 360, 0)),
    ],
)
def test_minute_accounting(text, month, expected):
    shift = parse_shift(text, 2026)
    assert count(shift, month, Settings()) == Totals(*expected)


@pytest.mark.parametrize(
    "text",
    [
        "31.02 04:00 - 05:00",
        "12.12 25:00 - 05:00",
        "12.12 22:00 - 22:00",
        "12.12 22:00 - 14.12.2026 06:00",
        "12.12 22:00 - 11.12.2026 23:00",
        "12.12 22:00 - 06:00 | перерыв 10:00-11:00",
        "12.12 22:00 - 06:00 | перерыв 23:00-01:00 | перерыв 00:30-02:00",
        "12.12 22:00 - 06:00 | перерыв 22:00-06:00",
        "12.12 22:00 - 06:00 | перерыв 01:00-01:00",
        "12.12 22:00 - 06:00 | перерыв 01:00-99:00",
        "12.12 04:00",
        "29.02.2026 04:00 - 06:00",
    ],
)
def test_invalid_shift(text):
    with pytest.raises(ValueError):
        parse_shift(text, 2026)


def test_year_transition_and_adjacent_months_conserve_minutes():
    shift = parse_shift("31.12.2026 22:00 - 06:00 | перерыв 23:30-00:30", 2026)
    assert shift.end == datetime(2027, 1, 1, 6)
    a = count(shift, "2026-12", Settings())
    b = count(shift, "2027-01", Settings())
    assert (a + b).minutes == 420
    assert a.minutes == 90
    assert b.minutes == 330


@pytest.mark.parametrize("text", ["NaN", "Infinity", "-1", "1.001", "10000001", "oops"])
def test_invalid_numbers(text):
    with pytest.raises(ValueError):
        number(text)


def test_decimal_comma():
    assert number("350,50") == D("350.50")


@pytest.mark.parametrize("month", ["2026-13", "2026-00", "2026-1", "2024-12", "2099-01", "12.2026"])
def test_invalid_month(month):
    with pytest.raises(ValueError):
        month_bounds(month)


def test_calendar_overrides_and_ordinary_weekend():
    settings = Settings(extra_holidays=["2026-12-12"], excluded_holidays=["2026-05-09"])
    assert count(parse_shift("12.12 06:00 - 10:00", 2026), "2026-12", settings).holiday == 240
    assert count(parse_shift("09.05 06:00 - 10:00", 2026), "2026-05", settings).holiday == 0
    assert count(parse_shift("12.12 06:00 - 10:00", 2026), "2026-12", Settings()).holiday == 0


@pytest.mark.parametrize(
    "base,expected",
    [
        (0, 0),
        (100000, 13000),
        (2400000, 312000),
        (2500000, 327000),
        (5000000, 702000),
        (20000000, 3402000),
        (50000000, 9402000),
        (50000100, 9402022),
    ],
)
def test_annual_tax_brackets(base, expected):
    assert annual_tax(D(base)) == D(expected)


def test_month_tax_at_boundary():
    pay = payroll(Totals(6000), Settings(rate="1000", ytd="2350000"))
    assert pay["gross"] == D(100000)
    assert pay["tax"] == D(14000)  # 50,000 * 13% + 50,000 * 15%
    assert pay["net"] == D(86000)


def test_night_and_holiday_are_additive():
    pay = payroll(Totals(480, 480, 480), Settings(rate="350", ytd="0"))
    assert pay["base"] == D(2800)
    assert pay["night"] == D(1120)
    assert pay["holiday"] == D(2800)
    assert pay["gross"] == D(6720)
    assert pay["tax"] == D(874)
    assert pay["net"] == D(5846)


def test_supplements_apply_to_tariff_only():
    pay = payroll(Totals(480, 480), Settings(rate="350", class_pct="10", zone_pct="15"))
    assert pay["class"] == D(280)
    assert pay["zone"] == D(420)
    assert pay["gross"] == D(4620)


def test_fractional_minute_pay_rounds_once_per_component():
    pay = payroll(Totals(1, 1), Settings(rate="350"))
    assert pay["base"] == D("5.83")
    assert pay["night"] == D("2.33")
    assert pay["gross"] == D("8.16")


def test_month_excess_does_not_add_automatic_overtime():
    pay = payroll(Totals(600), Settings(rate="100", norm="1"))
    assert pay["gross"] == D(1000)


def test_monthly_adjustment_is_one_component():
    assert payroll(Totals(), Settings(adjustment="1200"))["gross"] == D(1200)


def test_setting_validation_does_not_mutate_original():
    old = Settings()
    new = set_setting(old, "night_pct", "45", "2026-12")
    assert old.night_pct == "40" and new.night_pct == "45"
    with pytest.raises(ValueError):
        set_setting(old, "extra_holidays", "2027-01-01", "2026-12")
    with pytest.raises(ValueError):
        set_setting(old, "arbitrary_key", "1", "2026-12")


def test_rest_includes_previous_month_and_out_of_order_entry():
    a = parse_shift("30.11 22:00 - 06:00", 2026)
    b = parse_shift("01.12 10:00 - 22:30", 2026)
    warnings = rest_warnings([b, a], Settings(min_rest="16", max_shift="12"), "2026-12")
    assert len(warnings) == 2
    assert "4.00" in warnings[-1]


def test_rest_thresholds_disabled_by_default():
    shifts = [parse_shift("12.12 04:00 - 16:00", 2026), parse_shift("12.12 17:00 - 23:00", 2026)]
    assert rest_warnings(shifts, Settings(), "2026-12") == []


def test_forecast_does_not_pollute_actual():
    shifts = [parse_shift("12.12 06:00 - 10:00", 2026), parse_shift("13.12 06:00 - 10:00", 2026, True)]
    assert "Всего: 4 ч 00 мин" in summary(shifts, Settings(rate="100"), "2026-12")
    assert "Всего: 8 ч 00 мин" in summary(shifts, Settings(rate="100"), "2026-12", True)
    assert "база до месяца принята за 0" in summary([], Settings(), "2026-12")


def test_csv_utf8_and_formula_protection():
    shift = parse_shift("12.12 22:00 - 06:00 | =HYPERLINK(1)", 2026)
    data = export_csv([shift], Settings(), "2026-12")
    assert data.startswith(b"\xef\xbb\xbf")
    assert "'=HYPERLINK(1)" in data.decode("utf-8-sig")
    assert "480;480;0" in data.decode("utf-8-sig")
