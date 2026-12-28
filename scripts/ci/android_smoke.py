"""Capture real disposable Android emulator evidence; never a widget render."""
import datetime
import hashlib
import json
import os
import pathlib
import re
import subprocess
import time
import xml.etree.ElementTree as ET

PACKAGE = 'ru.logicpulse.depopulse'
APK = pathlib.Path('apps/depopulse/build/app/outputs/flutter-apk/app-debug.apk')
OUT = pathlib.Path('android-preview')
OUT.mkdir(exist_ok=True)


def adb(*args, binary=False):
    return subprocess.check_output(['adb', *args], timeout=45,
                                   text=not binary, stderr=subprocess.STDOUT)


def screen(name):
    (OUT / f'{name}.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))


def tree():
    adb('shell', 'uiautomator', 'dump', '/sdcard/depopulse-ui.xml')
    raw = adb('shell', 'cat', '/sdcard/depopulse-ui.xml')
    (OUT / 'last-ui.xml').write_text(raw)
    return ET.fromstring(raw)


def find_node(label, pattern=False):
    for node in tree().iter('node'):
        fields = [node.get('text', ''), node.get('content-desc', '')]
        if any((re.search(label, value) if pattern else label in value)
               for value in fields):
            bounds = [int(x) for x in re.findall(r'\d+', node.get('bounds', ''))]
            if len(bounds) == 4 and bounds[2] > bounds[0] and bounds[3] > bounds[1]:
                return bounds
    return None


def tap(label, pattern=False, scroll=False):
    for _ in range(8 if scroll else 3):
        if bounds := find_node(label, pattern):
            x1, y1, x2, y2 = bounds
            adb('shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))
            time.sleep(1)
            return
        if scroll:
            adb('shell', 'input', 'swipe', '360', '1200', '360', '500', '350')
        time.sleep(1)
    raise RuntimeError(f'Visible control not found: {label}')


deadline = time.monotonic() + 240
while time.monotonic() < deadline:
    try:
        if adb('shell', 'getprop', 'sys.boot_completed').strip() == '1':
            break
    except (subprocess.SubprocessError, OSError):
        pass
    time.sleep(3)
else:
    raise RuntimeError('Emulator did not boot')

original_font = adb('shell', 'settings', 'get', 'system', 'font_scale').strip()
original_theme = adb('shell', 'cmd', 'uimode', 'night').strip()
try:
    adb('shell', 'wm', 'size', '720x1560')
    adb('shell', 'wm', 'density', '320')
    adb('shell', 'input', 'keyevent', '82')
    adb('install', '-r', str(APK))
    adb('shell', 'cmd', 'uimode', 'night', 'no')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    adb('shell', 'am', 'start', '-W', '-n', f'{PACKAGE}/.MainActivity')
    time.sleep(5)
    screen('calendar-empty-light')
    now = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=3)
    first = now.strftime('%Y-%m-01')
    tap(r'^' + first + r'(?:,|$)', pattern=True)
    if not find_node('На этот день смен нет.'):
        raise RuntimeError('Selected day did not open')
    screen('day-empty')
    tap('Добавить смену')
    tap('Ночная · 20:00–08:00')
    screen('night-editor')
    tap('Сохранить смену', scroll=True)
    tap(r'^' + first + r'(?:,|$)', pattern=True)
    if not find_node('Ночная'):
        raise RuntimeError('Saved night shift not visible in selected day')
    screen('day-with-plan')
    adb('shell', 'input', 'keyevent', '4')
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    time.sleep(2)
    screen('calendar-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.3')
    time.sleep(3)
    tap(r'^' + first + r'(?:,|$)', pattern=True)
    screen('day-dark-large')
    if not adb('shell', 'pidof', PACKAGE).strip():
        raise RuntimeError('Application process stopped')
    (OUT / 'device.json').write_text(json.dumps({
        'commit': os.environ['GITHUB_SHA'],
        'device': adb('shell', 'getprop', 'ro.product.model').strip(),
        'sdk': adb('shell', 'getprop', 'ro.build.version.sdk').strip(),
        'apk_sha256': hashlib.sha256(APK.read_bytes()).hexdigest(),
        'data': 'One synthetic planned night shift on disposable emulator; no user records',
        'scope': 'Install, empty day, save plan, reopen day, light/dark, font scale 1.3',
    }, ensure_ascii=False, indent=2))
finally:
    if original_font == 'null':
        adb('shell', 'settings', 'delete', 'system', 'font_scale')
    else:
        adb('shell', 'settings', 'put', 'system', 'font_scale', original_font)
    mode = next((mode for mode in ('auto', 'yes', 'no')
                 if re.search(r'\b' + mode + r'\b', original_theme)), 'no')
    adb('shell', 'cmd', 'uimode', 'night', mode)
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
