class_name ContractProtocol
extends RefCounted

## Constants and small helpers for the published `/api/v3` wire protocol.

const WIRE_VERSION := ContractMetadata.WIRE_VERSION
const WIRE_PATH := ContractMetadata.WIRE_PATH
const PINNED_CONTRACT_RELEASE := ContractMetadata.PINNED_CONTRACT_RELEASE
const FIELD_TYPES: Array[String] = ContractMetadata.FIELD_TYPES
const RESPONSE_VISIBILITIES: Array[String] = ContractMetadata.RESPONSE_VISIBILITIES
const REQUEST_STATUSES: Array[String] = ContractMetadata.REQUEST_STATUSES

const CONFLICT_MESSAGES := {
	"table_closed": "This table is closed.",
	"request_state_invalid": "This request is no longer accepting that action.",
	"response_locked": "Your response is already locked in.",
	"host_must_close": "The host must close the table instead of leaving.",
}


static func endpoint(server_url: String, path: String) -> String:
	var base := server_url
	while base.ends_with("/"):
		base = base.left(-1)
	return base + WIRE_PATH + path


static func parse_contract_version(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return {}
	var regex := RegEx.new()
	regex.compile("^(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)(?:[-+][0-9A-Za-z.-]+)?$")
	var regex_match := regex.search(String(raw).strip_edges())
	if regex_match == null:
		return {}
	return {
		"major": int(regex_match.get_string(1)),
		"minor": int(regex_match.get_string(2)),
		"patch": int(regex_match.get_string(3)),
	}


static func check_protocol(protocol: Dictionary, required_wire_version: int) -> Dictionary:
	var wire_version: Variant = protocol.get("wire_version")
	if typeof(wire_version) != TYPE_INT and typeof(wire_version) != TYPE_FLOAT:
		return {
			"compatible": false, "message": "The server reported an invalid wire protocol version."
		}
	if int(wire_version) != required_wire_version:
		return {
			"compatible": false,
			"message":
			(
				"This client requires wire protocol version %d, but the server advertises %d."
				% [required_wire_version, int(wire_version)]
			),
		}
	var contract_version := str(protocol.get("contract_version", ""))
	if parse_contract_version(contract_version).is_empty():
		return {
			"compatible": false,
			"message":
			(
				"The server reported an unrecognized contract version (%s)."
				% (contract_version if contract_version != "" else "missing")
			),
		}
	var field_types: Variant = protocol.get("field_types", [])
	if typeof(field_types) != TYPE_ARRAY:
		return {
			"compatible": false,
			"message": "The server did not advertise supported input field types.",
		}
	for field_type: String in FIELD_TYPES:
		if not field_types.has(field_type):
			return {
				"compatible": false,
				"message": "The server does not advertise %s field support." % field_type,
			}
	var visibilities: Variant = protocol.get("response_visibilities", [])
	if typeof(visibilities) != TYPE_ARRAY:
		return {
			"compatible": false,
			"message": "The server did not advertise supported response visibility modes.",
		}
	for visibility: String in RESPONSE_VISIBILITIES:
		if not visibilities.has(visibility):
			return {
				"compatible": false,
				"message": "The server does not advertise %s response visibility." % visibility,
			}
	return {
		"compatible": true,
		"message": "Wire %d, contract %s" % [int(wire_version), contract_version],
	}


static func table_label(table_name: String, public_id: String) -> String:
	return "%s (%s)" % [table_name, public_id]


static func table_status_label(status: String) -> String:
	match status:
		"open":
			return "Open"
		"closed":
			return "Closed"
		_:
			return status


static func table_role_label(role: String) -> String:
	match role:
		"host":
			return "Host"
		"member":
			return "Member"
		_:
			return role


static func request_status_label(status: String) -> String:
	match status:
		"open":
			return "Open"
		"closed":
			return "Responses closed"
		"revealed":
			return "Revealed"
		"cancelled":
			return "Cancelled"
		_:
			return status


static func response_visibility_label(visibility: String) -> String:
	match visibility:
		"hidden_until_reveal":
			return "Private until reveal"
		"host_visible":
			return "Host can view responses"
		_:
			return visibility


static func field_type_label(field_type: String) -> String:
	match field_type:
		"single_choice":
			return "Single choice"
		"free_text":
			return "Free text"
		_:
			return field_type


static func is_known_response_visibility(visibility: String) -> bool:
	return RESPONSE_VISIBILITIES.has(visibility)


static func conflict_message(reason: String, fallback: String) -> String:
	if CONFLICT_MESSAGES.has(reason):
		return CONFLICT_MESSAGES[reason]
	return fallback
