class_name ContractMetadata
extends RefCounted

## Generated from the pinned Symposion contract. Do not edit by hand.
## Source: contract/RELEASE and contract/protocol/openapi.json.
## Regenerate with: make contract-metadata

const PINNED_CONTRACT_RELEASE := "4.0.0"
const WIRE_VERSION := 3
const WIRE_PATH := "/api/v3"
const FIELD_TYPES: Array[String] = ["single_choice", "free_text"]
const RESPONSE_VISIBILITIES: Array[String] = ["hidden_until_reveal", "host_visible"]
const REQUEST_STATUSES: Array[String] = ["open", "closed", "revealed", "cancelled"]
const TABLE_STATUSES: Array[String] = ["open", "closed"]
const MEMBER_ROLES: Array[String] = ["host", "member"]
const CONFLICT_REASONS: Array[String] = [
	"table_closed", "request_state_invalid", "response_locked", "host_must_close"
]
