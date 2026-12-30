#!/usr/bin/env python3
"""Verify the exported Godot Web payload and integration scripts."""

from __future__ import annotations

import argparse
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
    "https://telegram.org/js/telegram-web-app.js",
    "/config.js",
    "/qrcode.js",
    "/symposion.js",
)

REQUIRED_PCK_ENTRIES = (
    "profiles/rock_paper_scissors.json",
)


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("dist", nargs="?", type=Path, default=root / "dist")
    parser.add_argument("--packaged", action="store_true")
    args = parser.parse_args()
    dist = args.dist
    errors: list[str] = []
    for name in REQUIRED_FILES:
        path = dist / name
        if not path.is_file() or path.stat().st_size == 0:
            errors.append(f"missing or empty export file: {path}")
    index = dist / "index.html"
    if index.is_file():
        html = index.read_text(encoding="utf-8")
        positions: list[int] = []
        required_html = REQUIRED_HTML
        if args.packaged:
            required_html = REQUIRED_HTML[:2] + ('src="qrcode.js"', 'src="symposion.js"')
        for needle in required_html:
            position = html.find(needle)
            if position < 0:
                errors.append(f"index.html is missing integration script {needle}")
            positions.append(position)
        if all(position >= 0 for position in positions) and positions != sorted(positions):
            errors.append(
                "index.html integration scripts are out of order: "
                "telegram-web-app.js must load before other scripts"
            )
    pck = dist / "index.pck"
    if pck.is_file():
        payload = pck.read_bytes()
        for entry in REQUIRED_PCK_ENTRIES:
            if entry.encode("utf-8") not in payload:
                errors.append(f"index.pck is missing bundled profile artifact: {entry}")
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    sizes = ", ".join(f"{name}={((dist / name).stat().st_size)}" for name in REQUIRED_FILES)
    print(f"OK: Web export verified ({sizes})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
