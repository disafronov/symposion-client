#!/usr/bin/env python3
"""Verify pinned contract metadata, canonical handshake and bundled artifacts.

This complements the Godot contract tests with checks that cannot rely on
handwritten constants: the generated GDScript metadata must match the pinned
OpenAPI document and release tag, contract fixtures must use the canonical
versioned wire path without legacy path rewriting, and the bundled
rock-paper-scissors profile must match the pinned contract artifact.
"""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
GENERATOR_PATH = ROOT / "scripts" / "generate_contract_metadata.py"


def _load_generator() -> Any:
    """Load the metadata generator module from the scripts directory."""
    spec = importlib.util.spec_from_file_location(
        "generate_contract_metadata", GENERATOR_PATH
    )
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load generator module: {GENERATOR_PATH}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _load_json(path: Path) -> Any:
    """Load a JSON document with a readable error."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"cannot load {path}: {exc}") from exc


def main() -> int:
    """Run all metadata consistency checks and return a process status."""
    errors: list[str] = []
    generator = _load_generator()
    metadata = generator.derive_metadata(ROOT)

    release_tag = (ROOT / "contract" / "RELEASE").read_text(encoding="utf-8").strip()
    if metadata["pinned_contract_release"] != release_tag[1:]:
        errors.append(
            "pinned contract release does not derive from contract/RELEASE: "
            f"tag={release_tag} release={metadata['pinned_contract_release']}"
        )

    openapi = _load_json(ROOT / "contract" / "protocol" / "openapi.json")
    wire_const = (
        openapi["components"]["schemas"]["ProtocolInfo"]["properties"]["wire_version"][
            "const"
        ]
    )
    if metadata["wire_version"] != wire_const:
        errors.append(
            f"wire version {metadata['wire_version']} does not match OpenAPI const {wire_const}"
        )
    if metadata["wire_version"] != 3:
        errors.append("wire major must remain 3 for contract release v4.0.0")
    if metadata["wire_path"] != f"/api/v{metadata['wire_version']}":
        errors.append(
            f"wire path {metadata['wire_path']} is not canonical for wire version "
            f"{metadata['wire_version']}"
        )
    protocol_path = f"{metadata['wire_path']}/protocol"
    if metadata["protocol_path"] != protocol_path:
        errors.append(
            f"protocol endpoint {metadata['protocol_path']} does not match {protocol_path}"
        )

    generated = generator.render_metadata(metadata)
    generated_path = ROOT / "src" / "contract" / "contract_metadata.gd"
    if generated_path.read_text(encoding="utf-8") != generated:
        errors.append(f"{generated_path} is out of date with the pinned contract")

    fixture_dir = ROOT / "contract" / "fixtures"
    protocol_steps = 0
    for fixture_path in sorted(fixture_dir.glob("*.json")):
        fixture = _load_json(fixture_path)
        for step in fixture.get("steps", []):
            request = step.get("request") or {}
            path = request.get("path")
            if not isinstance(path, str):
                continue
            if path == "/v3" or path.startswith("/v3/"):
                errors.append(
                    f"{fixture_path.name} step {step.get('name')!r} uses legacy /v3 path"
                )
            if path != protocol_path and not path.startswith(metadata["wire_path"] + "/"):
                errors.append(
                    f"{fixture_path.name} step {step.get('name')!r} uses non-canonical "
                    f"path {path}"
                )
            if request.get("method") == "GET" and path == protocol_path:
                protocol_steps += 1
                expect = step.get("expect") or {}
                if expect.get("schema") != "ProtocolInfo":
                    errors.append(
                        f"{fixture_path.name} protocol discovery step does not expect ProtocolInfo"
                    )
                body = expect.get("body") or {}
                if body.get("wire_version") != metadata["wire_version"]:
                    errors.append(
                        f"{fixture_path.name} protocol discovery wire_version mismatch"
                    )
                if body.get("contract_version") != openapi["info"]["version"]:
                    errors.append(
                        f"{fixture_path.name} protocol discovery contract_version mismatch"
                    )
                if body.get("field_types") != metadata["field_types"]:
                    errors.append(
                        f"{fixture_path.name} protocol discovery field_types mismatch"
                    )
                if body.get("response_visibilities") != metadata["response_visibilities"]:
                    errors.append(
                        f"{fixture_path.name} protocol discovery response_visibilities mismatch"
                    )
    if protocol_steps == 0:
        errors.append("contract fixtures contain no canonical protocol discovery step")

    bundled_profile = ROOT / "profiles" / "rock_paper_scissors.json"
    pinned_profile = ROOT / "contract" / "profiles" / "rock_paper_scissors.json"
    if bundled_profile.read_bytes() != pinned_profile.read_bytes():
        errors.append(
            "bundled profiles/rock_paper_scissors.json differs from the pinned contract artifact"
        )

    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(
        "OK: contract metadata matches pinned OpenAPI and release tag "
        f"({metadata['wire_path']}, wire {metadata['wire_version']}, "
        f"release {metadata['pinned_contract_release']})"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
