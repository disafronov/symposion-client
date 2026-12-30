# Vendored Symposion contract

This directory contains a pinned snapshot of the normative Symposion wire
contract consumed by the client:

- Upstream repository: <https://github.com/disafronov/symposion-contract>
- Upstream release tag: `v4.0.0`
- Upstream commit: `652957fdaa0e53a73cba980c79c64190236b5b63`
  (`main`, tag `v4.0.0`)
- Contract version: `3.0.0` (OpenAPI `info.version` and protocol
  `contract_version`)
- Wire protocol major: `3`

The snapshot contains:

- `SPECIFICATION.md` - domain boundaries, generic request/response semantics
  and versioning policy.
- `protocol/PROTOCOL.md` - normative human-readable wire protocol v3.
- `protocol/openapi.json` - OpenAPI 3.1 schema; its `ProtocolInfo` schema and
  `/api/v3/protocol` endpoint are the single source of truth for the generated
  wire metadata (`scripts/generate_contract_metadata.py`).
- `fixtures/` - executable contract validation fixtures.
- `profiles/rock_paper_scissors.json` - bundled host-side reference profile
  artifact; `profiles/rock_paper_scissors.json` at the repository root must stay
  identical to this pinned copy.
- `scripts/validate_fixtures.py` - upstream fixture and schema validation.
- `RELEASE` - the exact pinned dependency release tag (`v4.0.0`). The client
  generated metadata derives `PINNED_CONTRACT_RELEASE` from this release tag,
  not from OpenAPI `info.version`.

When the contract publishes a new release, replace these files, update
`RELEASE`, regenerate `src/contract/contract_metadata.gd` with
`make contract-metadata`, and commit the regenerated file. Do not edit the
vendored contract or the generated metadata by hand.
