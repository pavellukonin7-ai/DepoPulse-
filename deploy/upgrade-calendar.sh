#!/usr/bin/env bash
set -euo pipefail
# Existing DepoPulse only. Run as root; BOT_TOKEN is never printed.
[ "$(id -u)" = 0 ] || { echo 'Запустите под root.' >&2; exit 1; }
revision="${1:?Укажите проверенный полный SHA коммита DepoPulse}"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || { echo 'Нужен SHA из 40 символов.' >&2; exit 1; }
cd /opt/depopulse
exec 9>/run/lock/depopulse-calendar.lock
flock -n 9 || { echo 'Обновление DepoPulse уже выполняется.' >&2; exit 1; }
current_id=$(docker compose ps -q bot)
[ -n "$current_id" ] || { echo 'Работающий контейнер bot не найден; изменений нет.' >&2; exit 1; }
stamp=$(date -u +%Y%m%dT%H%M%SZ)
backup_dir="/var/backups/depopulse/calendar-$stamp"
install -d -m 700 "$backup_dir"
stage=$(mktemp -d /opt/depopulse-candidate.XXXXXX)
trap 'rm -rf "$stage"' EXIT
curl --fail --location --proto '=https' --tlsv1.2 --retry 2 \
  "https://codeload.github.com/pavellukonin7-ai/DepoPulse-/tar.gz/$revision" -o "$stage/source.tar.gz"
tar -xzf "$stage/source.tar.gz" --strip-components=1 -C "$stage"
new_image="depopulse:calendar-$stamp"
old_image="depopulse:rollback-$stamp"
# Build completely before touching the running service.
docker build --network=host -t "$new_image" "$stage"
docker tag "$(docker inspect "$current_id" --format '{{.Image}}')" "$old_image"
tar --exclude=.env --exclude=data --exclude=backups --exclude=.git -czf "$backup_dir/source.tar.gz" .
backup_name="calendar-backup-$stamp.db"
docker compose exec -T bot python -c \
  "import sqlite3; a=sqlite3.connect('file:/app/data/depopulse.db?mode=ro',uri=True); assert a.execute('PRAGMA quick_check').fetchone()==('ok',); b=sqlite3.connect('/app/data/$backup_name'); a.backup(b); print('SQLite backup: OK')"
docker compose cp "bot:/app/data/$backup_name" "$backup_dir/database.db" >/dev/null
chmod 600 "$backup_dir/database.db"
docker compose exec -T bot python -c "from pathlib import Path; Path('/app/data/$backup_name').unlink()"
printf 'services:\n  bot:\n    image: %s\n' "$new_image" > "$backup_dir/candidate.yaml"
printf 'services:\n  bot:\n    image: %s\n' "$old_image" > "$backup_dir/rollback.yaml"
# Source files only: compose, .env, data and other applications retain their configuration.
cp "$stage/depopulse/bot.py" depopulse/bot.py
cp "$stage/depopulse/store.py" depopulse/store.py
cp "$stage/depopulse/calendar_ui.py" depopulse/calendar_ui.py
rollback() {
  tar -xzf "$backup_dir/source.tar.gz" -C /opt/depopulse
  docker compose -f compose.yaml -f "$backup_dir/rollback.yaml" up -d --no-deps --no-build bot
  echo "Обновление отменено. Резервные копии: $backup_dir" >&2
}
if ! docker compose -f compose.yaml -f "$backup_dir/candidate.yaml" up -d --no-deps --no-build bot; then
  rollback; exit 1
fi
sleep 8
cid=$(docker compose ps -q bot)
if [ -z "$cid" ] || [ "$(docker inspect "$cid" --format '{{.State.Running}} {{.RestartCount}}')" != 'true 0' ]; then
  rollback; exit 1
fi
python3 - "$revision" "$new_image" "$backup_dir" "$cid" <<'PY'
import json, os, pathlib, sys, datetime
path = pathlib.Path('/opt/depopulse/deployment-status.json')
temporary = path.with_suffix('.tmp')
temporary.write_text(json.dumps({
    'revision': sys.argv[1],
    'image': sys.argv[2],
    'backup_dir': sys.argv[3],
    'container_id': sys.argv[4],
    'installed_at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
    'startup_check': 'running; restart_count=0',
    'user_flow_check': 'pending /calendar and /backup'
}, ensure_ascii=False, indent=2) + '\n')
temporary.chmod(0o644)
os.replace(temporary, path)
PY
docker compose ps bot
printf 'Установлено. Резервные копии: %s\nПроверьте /calendar и /backup в боте.\n' "$backup_dir"
