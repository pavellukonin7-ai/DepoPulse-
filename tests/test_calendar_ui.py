from datetime import date

import pytest

from depopulse.calendar_ui import adjacent, calendar_markup


def test_calendar_leap_and_bounds():
    markup = calendar_markup("2028-02", [], date(2028, 2, 29))
    days = [b for row in markup.inline_keyboard for b in row if b.callback_data.startswith("day:")]
    assert len(days) == 30  # 29 dates and Today shortcut
    assert any(b.text == "[29]" for b in days)
    assert adjacent("2026-12", 1) == "2027-01"
    with pytest.raises(ValueError):
        adjacent("2098-12", 1)
    assert all(len(b.callback_data.encode()) <= 64 for row in markup.inline_keyboard for b in row)
