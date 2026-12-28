#!/usr/bin/env python3
"""Verify the exported Godot Web payload and integration scripts."""

from __future__ import annotations

from pathlib import Path
import sys


REQUIRED_FILES = (
    "index.html",
    "index.js",
    "index.wasm",
    "index.pck",
    "symposion.js",
    "qrcode.js",
)

REQUIRED_HTML = (
    "/config.js",
    "https://telegram.org/js/telegram-web-app.js",
    "/qrcode.js",
    "/symposion.js",
)


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    dist = root / "dist"
    errors: list[str] = []
    for name in REQUIRED_FILES:
        path = dist / name
        if not path.is_file() or path.stat().st_size == 0:
            errors.append(f"missing or empty export file: {path}")
    index = dist / "index.html"
    if index.is_file():
        html = index.read_text(encoding="utf-8")
        for needle in REQUIRED_HTML:
            if needle not in html:
                errors.append(f"index.html is missing integration script {needle}")
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    sizes = ", ".join(f"{name}={((dist / name).stat().st_size)}" for name in REQUIRED_FILES)
    print(f"OK: Web export verified ({sizes})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
