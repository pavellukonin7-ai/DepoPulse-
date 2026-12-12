"""Consistent SQLite online backup, including committed WAL data."""

import argparse
import os
import sqlite3
from datetime import datetime, timezone
from pathlib import Path


def backup(source: Path, folder: Path) -> Path:
    if not source.is_file():
        raise ValueError("Файл базы не найден.")
    os.umask(0o077)
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / ("depopulse-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ") + ".db")
    with sqlite3.connect(source.resolve().as_uri() + "?mode=ro", uri=True) as src:
        with sqlite3.connect(target) as dst:
            src.backup(dst)
            if dst.execute("PRAGMA quick_check").fetchone()[0] != "ok":
                raise RuntimeError("Проверка резервной копии не пройдена.")
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Резервная копия базы DepoPulse")
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    print(backup(args.source, args.destination))
