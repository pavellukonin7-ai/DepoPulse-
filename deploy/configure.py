"""One-time server setup. Token is entered in the user's SSH terminal, never in chat."""

import getpass
import json
import os
import re
import secrets
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPECTED_USERNAME = "LogicPulseDepoBot"


class SetupError(Exception):
    pass


def api(token, method, payload=None):
    request = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/{method}",
        data=json.dumps(payload or {}).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=25) as response:
            data = json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 401:
            raise SetupError("Telegram отклонил токен. Проверьте его в @BotFather.") from None
        if error.code == 409:
            raise SetupError(
                "Этот бот уже используется другим polling-процессом или webhook. Нужен отдельный новый бот."
            ) from None
        raise SetupError(f"Ошибка Telegram HTTP {error.code}. Токен не записан.") from None
    except Exception:
        raise SetupError("Не удалось связаться с Telegram. Проверьте сеть и повторите настройку.") from None
    if not isinstance(data, dict) or not data.get("ok"):
        raise SetupError("Telegram не подтвердил запрос. Настройка остановлена.")
    return data["result"]


def claim_owner(updates, challenge, not_before):
    """Only a fresh private /start with the unpredictable challenge can claim ownership."""
    for update in updates:
        message = update.get("message", {})
        chat = message.get("chat", {})
        sender = message.get("from", {})
        if (
            chat.get("type") == "private"
            and isinstance(sender.get("id"), int)
            and sender["id"] > 0
            and sender["id"] == chat.get("id")
            and not sender.get("is_bot", False)
            and message.get("date", 0) >= not_before
            and message.get("text", "").strip() == f"/start {challenge}"
        ):
            return sender["id"]
    return None


def write_env(path, token, owner):
    if not re.fullmatch(r"\d{5,}:[A-Za-z0-9_-]{20,}", token):
        raise SetupError("Неверный формат токена.")
    if not isinstance(owner, int) or owner <= 0:
        raise SetupError("Не подтверждён Telegram ID владельца.")
    if path.exists():
        for line in path.read_text().splitlines():
            if line.startswith("BOT_TOKEN=") and line.split("=", 1)[1].strip() not in {"", "PASTE_TOKEN_HERE"}:
                raise SetupError("Бот уже настроен. Файл .env оставлен без изменений.")
    fd, temporary = tempfile.mkstemp(prefix=".env-setup-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            os.fchmod(file.fileno(), 0o600)
            file.write(f"BOT_TOKEN={token}\nALLOWED_USER_IDS={owner}\nDATABASE_PATH=data/depopulse.db\n")
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main():
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise SetupError(
            "Запустите настройку в своём терминале через ssh -t. Ввод токена через журнал команд отключён."
        )
    os.umask(0o077)
    path = ROOT / ".env"
    if path.exists() and any(
        line.startswith("BOT_TOKEN=") and line.split("=", 1)[1].strip() not in {"", "PASTE_TOKEN_HERE"}
        for line in path.read_text().splitlines()
    ):
        raise SetupError("Бот уже настроен. Для проверки используйте docker compose ps в /opt/depopulse.")
    print(
        "DepoPulse · первоначальная настройка\nТокен вводится скрыто; в чат и историю команд не попадает.", flush=True
    )
    token = getpass.getpass("Вставьте токен НОВОГО бота из @BotFather и нажмите Enter: ").strip()
    if not re.fullmatch(r"\d{5,}:[A-Za-z0-9_-]{20,}", token):
        raise SetupError("Неверный формат токена. Получите его у @BotFather.")
    bot = api(token, "getMe")
    username = bot.get("username", "")
    if not bot.get("is_bot") or not re.fullmatch(r"[A-Za-z0-9_]{5,32}", username):
        raise SetupError("Не удалось подтвердить имя бота.")
    if username.lower() != EXPECTED_USERNAME.lower():
        raise SetupError(f"Токен принадлежит другому боту. Нужен токен @{EXPECTED_USERNAME}; настройки не изменены.")
    if api(token, "getWebhookInfo").get("url"):
        raise SetupError("У этого бота настроен webhook. Используйте отдельного нового бота; webhook не изменён.")
    challenge = "depo_" + secrets.token_urlsafe(18)
    since = int(time.time()) - 5
    print(f"\nТокен проверен. Бот: @{username}", flush=True)
    print("Подтвердите свой Telegram-аккаунт: откройте ссылку и нажмите «Запустить» / Start:", flush=True)
    print(f"https://t.me/{username}?start={challenge}\nОжидание до 3 минут…", flush=True)
    deadline, offset, owner = time.monotonic() + 180, 0, None
    while time.monotonic() < deadline:
        updates = api(token, "getUpdates", {"timeout": 10, "offset": offset, "allowed_updates": ["message"]})
        owner = claim_owner(updates, challenge, since)
        if updates:
            offset = max(update["update_id"] for update in updates) + 1
        if owner:
            api(token, "getUpdates", {"offset": offset, "timeout": 0, "allowed_updates": ["message"]})
            break
    if not owner:
        raise SetupError("Подтверждение не получено за 3 минуты. Запустите настройку заново; токен не сохранён.")
    write_env(path, token, owner)
    print(f"Аккаунт подтверждён: Telegram ID {owner}. Доступ разрешён только ему. Настройки сохранены.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        raise SystemExit("\nНастройка отменена.") from None
    except SetupError as error:
        raise SystemExit(str(error)) from None
