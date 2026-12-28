"""Native UIAutomator acceptance of an already-built APK, with no Dart tooling."""
import datetime
import hashlib
import json
import os
import pathlib
import re
import subprocess
import time
import xml.etree.ElementTree as ET

from fixture import make

OUT = pathlib.Path('android-acceptance')
OUT.mkdir(exist_ok=True)
APP = 'ru.logicpulse.depopulse'
APK = pathlib.Path(os.environ.get('DEPOPULSE_APK', 'prebuilt/android/app-debug.apk'))
MONTH = next(iter(make()['profiles']))
DAY = MONTH + '-10'


def adb(*args, binary=False):
    return subprocess.check_output(['adb', *args], timeout=50,
                                   text=not binary, stderr=subprocess.STDOUT)


def shot(name):
    (OUT / f'{name}.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))


def nodes():
    adb('shell', 'uiautomator', 'dump', '/sdcard/depopulse-ui.xml')
    raw = adb('shell', 'cat', '/sdcard/depopulse-ui.xml')
    (OUT / 'last-ui.xml').write_text(raw)
    return list(ET.fromstring(raw).iter('node'))


def bounds(node):
    values = [int(x) for x in re.findall(r'\d+', node.get('bounds', ''))]
    return values if len(values) == 4 and values[2] > values[0] and values[3] > values[1] else None


def find(label, pattern=False):
    candidates = []
    for node in nodes():
        values = [node.get('text', ''), node.get('content-desc', ''), node.get('resource-id', '')]
        matched = any(re.search(label, v) if pattern else label in v for v in values)
        rectangle = bounds(node)
        if matched and rectangle:
            exact = any(v == label for v in values)
            area = (rectangle[2] - rectangle[0]) * (rectangle[3] - rectangle[1])
            # The sheet's drag handle also exposes "Close" to accessibility.
            # For this label choose the visible footer button, not the handle.
            footer = -rectangle[1] if label == 'Закрыть' else 0
            candidates.append((not exact, footer, area, rectangle))
    return min(candidates)[3] if candidates else None


def tap_at(rectangle):
    x1, y1, x2, y2 = rectangle
    adb('shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))
    time.sleep(0.7)


def scroll():
    adb('shell', 'input', 'swipe', '360', '1200', '360', '500', '350')
    time.sleep(0.4)


def tap(label, pattern=False, scrolling=False):
    for _ in range(10 if scrolling else 4):
        if rectangle := find(label, pattern):
            tap_at(rectangle)
            return
        if scrolling:
            scroll()
        time.sleep(0.5)
    shot('failure-control')
    raise AssertionError('Visible control missing: ' + label)


def require(label):
    for _ in range(3):
        if find(label):
            return
        time.sleep(0.5)
    shot('failure-state')
    raise AssertionError('Expected UI state missing: ' + label)


def fill(label, value):
    identifier = {
        'Депо': 'depot', 'Должность': 'role', 'Часовая ставка · ₽/ч': 'rate',
        'Норма этого месяца · ч': 'norm', 'Тип работы': 'kind',
        'Неоплачиваемые перерывы · ЧЧ:ММ-ЧЧ:ММ': 'breaks',
        'Заметка · необязательно': 'note',
    }[label]
    for _ in range(8):
        rectangle = find('depopulse-field-' + identifier)
        if rectangle:
            tap_at(rectangle)
            adb('shell', 'input', 'keyevent', '123')
            adb('shell', 'input', 'keyevent', *(['67'] * 64))
            adb('shell', 'input', 'text', value.replace(' ', '%s'))
            time.sleep(0.4)
            if re.search(r'(?:mInputShown|isInputViewShown)=true',
                         adb('shell', 'dumpsys', 'input_method')):
                adb('shell', 'input', 'keyevent', '4')
                time.sleep(0.4)
            return
        scroll()
    raise AssertionError('Editable field missing: ' + label)


def date(day):
    tap('^' + re.escape(day) + r'(?:,|$)', pattern=True)


def choose_file(name):
    if not find(name):
        for label in ('Show roots', 'Показать корневые папки', 'Open navigation drawer'):
            if find(label):
                tap(label)
                break
        for label in ('Downloads', 'Загрузки', 'Скачанные файлы'):
            if find(label):
                tap(label)
                break
    tap(name)


deadline = time.monotonic() + 240
while time.monotonic() < deadline:
    try:
        if adb('shell', 'getprop', 'sys.boot_completed').strip() == '1':
            break
    except (subprocess.SubprocessError, OSError):
        pass
    time.sleep(3)
else:
    raise RuntimeError('Disposable emulator did not boot')

completed = []
try:
    adb('shell', 'wm', 'size', '720x1560')
    adb('shell', 'wm', 'density', '320')
    adb('shell', 'settings', 'put', 'secure', 'show_ime_with_hard_keyboard', '1')
    adb('shell', 'input', 'keyevent', '82')
    adb('install', str(APK))
    fixture = OUT / 'DepoPulseFixture.json'
    fixture.write_text(json.dumps(make(), ensure_ascii=False))
    adb('push', str(fixture), '/sdcard/Download/DepoPulseFixture.json')
    adb('shell', 'cmd', 'uimode', 'night', 'no')
    adb('shell', 'am', 'start', '-W', '-n', APP + '/.MainActivity')
    time.sleep(3)
    require('DepoPulse')
    tap('Предыдущий месяц')
    date(DAY)
    tap('Добавить смену')
    tap('Ночная · 20:00–08:00')
    require('Добавить смену')
    shot('01-night-editor')
    tap('Сохранить смену', scrolling=True)
    date(DAY)
    require('Ночная')
    require('План')
    tap('Закрыть')
    completed.append('create planned night')

    tap('Профиль')
    tap('Тариф, норма и доплаты')
    fill('Депо', 'Synthetic depot')
    fill('Должность', 'Driver')
    fill('Часовая ставка · ₽/ч', '350')
    fill('Норма этого месяца · ч', '168')
    tap('Сохранить профиль', scrolling=True)
    tap('Итоги')
    require('0 ч 00 мин')
    tap('Включить введённый план')
    require('12 ч 00 мин')
    shot('02-plan-report')
    completed.append('monthly profile and plan excluded from actual')

    tap('Календарь')
    date(DAY)
    tap('Ночная')
    require('Изменить смену')
    fill('Тип работы', 'Night accepted')
    tap('Плановая смена', scrolling=True)
    fill('Неоплачиваемые перерывы · ЧЧ:ММ-ЧЧ:ММ', '01:00-01:30, 04:00-04:15')
    fill('Заметка · необязательно', 'Saved native note')
    tap('Сохранить смену', scrolling=True)
    tap('Итоги')
    require('11 ч 15 мин')
    require('7 ч 15 мин')
    shot('03-actual-report')
    tap('Оценка на руки', scrolling=True)
    shot('04-pay-estimate')
    completed.append('edit to actual with two unpaid breaks and payroll')

    adb('shell', 'am', 'force-stop', APP)
    adb('shell', 'am', 'start', '-W', '-n', APP + '/.MainActivity')
    time.sleep(2)
    tap('Предыдущий месяц')
    date(DAY)
    require('Night accepted')
    require('Факт')
    shot('05-after-process-restart')
    tap('Закрыть')
    completed.append('persistence after process restart')

    tap('Профиль')
    tap('Импортировать JSON', scrolling=True)
    choose_file('DepoPulseFixture.json')
    require('Заменить график?')
    tap('Заменить')
    tap('Календарь')
    date(MONTH + '-15')
    require('Imported shift')
    shot('06-native-file-import')
    tap('Закрыть')
    tap('Профиль')
    tap('Отменить последний импорт', scrolling=True)
    tap('Вернуть')
    tap('Календарь')
    date(DAY)
    require('Night accepted')
    shot('07-import-undo')
    tap('Закрыть')
    completed.append('OS file picker JSON import and undo')

    tap('Профиль')
    tap('Сохранить резервную копию JSON', scrolling=True)
    time.sleep(1)
    require('DepoPulse_backup')
    shot('08-json-share-sheet')
    completed.append('JSON export opens native share sheet')
finally:
    (OUT / 'acceptance.json').write_text(json.dumps({
        'app_source': os.environ['APP_SOURCE_COMMIT'],
        'test_source': os.environ['GITHUB_SHA'],
        'apk_sha256': hashlib.sha256(APK.read_bytes()).hexdigest(),
        'device': adb('shell', 'getprop', 'ro.product.model').strip(),
        'data': 'Synthetic fixture on a disposable emulator only',
        'completed': completed,
    }, ensure_ascii=False, indent=2))
