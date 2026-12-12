#!/usr/bin/env bash
set -euo pipefail
cd /opt/depopulse
python3 deploy/configure.py
docker compose up -d --no-build
docker compose ps
printf '\nDepoPulse запущен. Откройте бота в Telegram: /start → Профиль.\n'
