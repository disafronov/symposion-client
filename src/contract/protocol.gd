class_name ContractProtocol
extends RefCounted

## Constants and small helpers for the published `/v1` wire protocol.

const WIRE_VERSION := 1
const PINNED_CONTRACT_RELEASE := "1.1.0"
const RPS_GAME_TYPE := "rock_paper_scissors"
const RPS_CHOICES: Array[String] = ["rock", "paper", "scissors"]
const GAME_STATUSES: Array[String] = ["open", "active", "completed", "cancelled"]

const CONFLICT_MESSAGES := {
	"table_closed": "This table is closed.",
	"game_in_progress": "A game is already in progress at this table.",
	"game_state_invalid": "The game state changed. Please try again.",
	"not_enough_players": "At least two players are needed before the game can start.",
	"not_all_submitted": "Every player must submit a choice before the organiser can reveal them.",
	"choice_locked": "Your choice is already locked in.",
	"active_game_member": "A player in an active game cannot leave the table.",
	"organizer_must_close": "The organiser must close the table instead of leaving.",
}


static func endpoint(server_url: String, path: String) -> String:
	var base := server_url
	while base.ends_with("/"):
		base = base.left(-1)
	return base + "/v1" + path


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
	return {
		"compatible": true,
		"message": "Wire %d, contract %s" % [int(wire_version), contract_version],
	}


static func choice_label(choice: Variant) -> String:
	if typeof(choice) != TYPE_STRING or choice == "":
		return ""
	match String(choice).to_lower():
		"rock":
			return "Rock"
		"paper":
			return "Paper"
		"scissors":
			return "Scissors"
		_:
			var text := String(choice)
			return text.left(1).to_upper() + text.substr(1)


static func game_type_label(game_type: String) -> String:
	if game_type == RPS_GAME_TYPE:
		return "Rock Paper Scissors"
	return game_type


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
		"organizer":
			return "Organizer"
		"member":
			return "Member"
		_:
			return role


static func game_status_label(status: String) -> String:
	match status:
		"open":
			return "Waiting for players"
		"active":
			return "In progress"
		"completed":
			return "Completed"
		"cancelled":
			return "Cancelled"
		_:
			return status


static func conflict_message(reason: String, fallback: String) -> String:
	if CONFLICT_MESSAGES.has(reason):
		return CONFLICT_MESSAGES[reason]
	return fallback
