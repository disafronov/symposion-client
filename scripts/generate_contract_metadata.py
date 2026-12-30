#!/usr/bin/env python3
"""Generate GDScript wire metadata from the pinned Symposion contract.

The pinned contract snapshot under ``contract/`` is the single source of truth:

- ``WIRE_VERSION`` comes from
  ``components.schemas.ProtocolInfo.properties.wire_version.const``.
- ``WIRE_PATH`` is the canonical versioned base path derived from the OpenAPI
  protocol endpoint path (for example ``/api/v3/protocol`` -> ``/api/v3``).
- ``PINNED_CONTRACT_RELEASE`` comes from the exact dependency release tag in
  ``contract/RELEASE`` (leading ``v`` stripped), not from OpenAPI
  ``info.version``.
- Capability and lifecycle lists come from the corresponding OpenAPI schemas.

The generated GDScript module is committed and checked by CI so runtime code
never needs network access or independently maintained duplicate constants.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
CONTRACT_ROOT = ROOT / "contract"
RELEASE_PATH = CONTRACT_ROOT / "RELEASE"
OPENAPI_PATH = CONTRACT_ROOT / "protocol" / "openapi.json"
OUTPUT_PATH = ROOT / "src" / "contract" / "contract_metadata.gd"

RELEASE_TAG_PATTERN = re.compile(r"^v([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)$")


def _load_json(path: Path) -> Any:
    """Load a JSON document and report a readable error on failure."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot load {path}: {exc}") from exc


def _string_list(value: Any, what: str) -> list[str]:
    """Validate a non-empty list of strings."""
    if not isinstance(value, list) or not value:
        raise ValueError(f"OpenAPI {what} must be a non-empty list")
    if not all(isinstance(item, str) and item for item in value):
        raise ValueError(f"OpenAPI {what} must contain non-empty strings only")
    return list(value)


def _resolve_pointer(document: Any, reference: str) -> Any:
    """Resolve a local JSON pointer such as #/components/schemas/Example."""
    if not reference.startswith("#/"):
        raise ValueError(f"unsupported non-local reference: {reference}")
    node = document
    for raw_part in reference[2:].split("/"):
        part = raw_part.replace("~1", "/").replace("~0", "~")
        if not isinstance(node, dict) or part not in node:
            raise ValueError(f"unresolvable reference: {reference}")
        node = node[part]
    return node


def _schema(document: dict[str, Any], name: str) -> dict[str, Any]:
    """Return a named OpenAPI component schema."""
    schemas = document.get("components", {}).get("schemas", {})
    schema = schemas.get(name)
    if not isinstance(schema, dict):
        raise ValueError(f"OpenAPI is missing components.schemas.{name}")
    return schema


def _known_values(schema_name: str, document: dict[str, Any], source: str) -> list[str]:
    """Read a known value list from an OpenAPI schema."""
    schema = _schema(document, schema_name)
    values = schema.get(source)
    if values is None and schema.get("$ref"):
        values = _resolve_pointer(document, str(schema["$ref"])).get(source)
    return _string_list(values, f"{schema_name}.{source}")


def _protocol_path(document: dict[str, Any]) -> str:
    """Find the unique protocol discovery endpoint path."""
    paths = document.get("paths", {})
    candidates = [
        path
        for path, operations in paths.items()
        if path.endswith("/protocol")
        and isinstance(operations, dict)
        and "get" in operations
    ]
    if len(candidates) != 1:
        raise ValueError(
            f"OpenAPI must declare exactly one GET protocol endpoint, found {candidates}"
        )
    return candidates[0]


def derive_metadata(root: Path = ROOT) -> dict[str, Any]:
    """Derive all wire metadata from the pinned contract snapshot."""
    contract_root = root / "contract"
    release_path = contract_root / "RELEASE"
    openapi_path = contract_root / "protocol" / "openapi.json"

    tag = release_path.read_text(encoding="utf-8").strip()
    match = RELEASE_TAG_PATTERN.fullmatch(tag)
    if not match:
        raise ValueError(f"contract/RELEASE must contain an exact release tag: {tag!r}")
    pinned_release = match.group(1)

    document = _load_json(openapi_path)
    protocol_info = _schema(document, "ProtocolInfo")
    wire_property = protocol_info.get("properties", {}).get("wire_version")
    if not isinstance(wire_property, dict) or "const" not in wire_property:
        raise ValueError("ProtocolInfo.properties.wire_version.const is missing")
    wire_version = wire_property["const"]
    if type(wire_version) is not int or wire_version < 1:
        raise ValueError("ProtocolInfo.properties.wire_version.const must be a positive integer")

    protocol_path = _protocol_path(document)
    wire_path = protocol_path[: -len("/protocol")]
    if not wire_path.startswith("/") or wire_path.endswith("/"):
        raise ValueError(f"invalid canonical wire base path derived from {protocol_path}")

    table_status = (
        _schema(document, "TableView")
        .get("properties", {})
        .get("status", {})
        .get("enum")
    )
    table_role = (
        _schema(document, "TableMember")
        .get("properties", {})
        .get("role", {})
        .get("enum")
    )

    return {
        "pinned_contract_release": pinned_release,
        "wire_version": wire_version,
        "wire_path": wire_path,
        "protocol_path": protocol_path,
        "field_types": _known_values("FieldType", document, "x-known-values"),
        "response_visibilities": _known_values(
            "ResponseVisibility", document, "x-known-values"
        ),
        "request_statuses": _known_values("RequestStatus", document, "enum"),
        "table_statuses": _string_list(table_status, "TableView.status.enum"),
        "member_roles": _string_list(table_role, "TableMember.role.enum"),
        "conflict_reasons": _known_values(
            "ConflictReason", document, "x-known-values"
        ),
    }


def _gd_string(value: str) -> str:
    """Render a JSON-compatible string literal for GDScript."""
    return json.dumps(value, ensure_ascii=True)


def _gd_string_array(values: list[str]) -> str:
    """Render a typed GDScript string array literal on one line."""
    return "[" + ", ".join(_gd_string(value) for value in values) + "]"


def _gd_array_const(name: str, values: list[str]) -> str:
    """Render a typed GDScript string array constant in gdformat style."""
    prefix = f"const {name}: Array[String] = "
    single_line = prefix + _gd_string_array(values)
    if len(single_line) <= 100:
        return single_line
    continuation = "\t" + " ".join(
        _gd_string(value) + ("," if index < len(values) - 1 else "")
        for index, value in enumerate(values)
    )
    if len(continuation) <= 100:
        return prefix + "[\n" + continuation + "\n]"
    items = "\n".join(
        "\t" + _gd_string(value) + "," for value in values
    )
    return prefix + "[\n" + items + "\n]"


def render_metadata(metadata: dict[str, Any]) -> str:
    """Render deterministic GDScript source for the generated metadata module."""
    lines = [
        "class_name ContractMetadata",
        "extends RefCounted",
        "",
        "## Generated from the pinned Symposion contract. Do not edit by hand.",
        "## Source: contract/RELEASE and contract/protocol/openapi.json.",
        "## Regenerate with: make contract-metadata",
        "",
        f"const PINNED_CONTRACT_RELEASE := {_gd_string(metadata['pinned_contract_release'])}",
        f"const WIRE_VERSION := {metadata['wire_version']}",
        f"const WIRE_PATH := {_gd_string(metadata['wire_path'])}",
        _gd_array_const("FIELD_TYPES", metadata["field_types"]),
        _gd_array_const("RESPONSE_VISIBILITIES", metadata["response_visibilities"]),
        _gd_array_const("REQUEST_STATUSES", metadata["request_statuses"]),
        _gd_array_const("TABLE_STATUSES", metadata["table_statuses"]),
        _gd_array_const("MEMBER_ROLES", metadata["member_roles"]),
        _gd_array_const("CONFLICT_REASONS", metadata["conflict_reasons"]),
        "",
    ]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    """Write the generated metadata or verify that it is up to date."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify the generated file matches the pinned contract without writing",
    )
    args = parser.parse_args(argv)

    try:
        expected = render_metadata(derive_metadata(ROOT))
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if args.check:
        try:
            current = OUTPUT_PATH.read_text(encoding="utf-8")
        except OSError as exc:
            print(f"ERROR: cannot read {OUTPUT_PATH}: {exc}", file=sys.stderr)
            return 1
        if current != expected:
            print(
                f"ERROR: {OUTPUT_PATH} is out of date with the pinned contract; "
                "run `make contract-metadata`",
                file=sys.stderr,
            )
            return 1
        print(f"OK: {OUTPUT_PATH} matches the pinned contract metadata")
        return 0

    if not OUTPUT_PATH.parent.is_dir():
        OUTPUT_PATH.parent.mkdir(parents=True)
    OUTPUT_PATH.write_text(expected, encoding="utf-8")
    print(f"Wrote {OUTPUT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
