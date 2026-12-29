class_name ContractValidate
extends RefCounted

## Runtime validation of `/v1` responses. Unknown fields are ignored so future
## compatible contract releases can add fields safely.

const TABLE_STATUSES: Array[String] = ["open", "closed"]
const MEMBER_ROLES: Array[String] = ["organizer", "member"]
const GAME_ROLES: Array[String] = ["player", "observer"]
const GAME_STATUSES: Array[String] = ["open", "active", "completed", "cancelled"]
const GAME_TYPE_PATTERN := "^[a-z][a-z0-9_]*$"
const RPS_GAME_TYPE := "rock_paper_scissors"
const RPS_CHOICES: Array[String] = ["rock", "paper", "scissors"]
const TABLE_NAME_MAX_LENGTH := 64


static func _ok(value: Dictionary) -> Dictionary:
	return {"ok": true, "value": value, "message": ""}


static func _invalid(what: String) -> Dictionary:
	return {
		"ok": false,
		"value": {},
		"message": "The server returned an invalid %s response." % what,
	}


static func _is_record(value: Variant) -> bool:
	return typeof(value) == TYPE_DICTIONARY


static func _is_id(value: Variant) -> bool:
	return typeof(value) == TYPE_STRING and value != ""


static func _id_field(record: Dictionary, field: String) -> String:
	var value: Variant = record.get(field)
	return String(value) if _is_id(value) else ""


static func _is_game_type(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING or value == "":
		return false
	var regex := RegEx.new()
	regex.compile(GAME_TYPE_PATTERN)
	return regex.search(String(value)) != null


## Accepts the contract's editable table name: trimmed, 1-64 characters, no
## control characters. Parentheses around the public id are presentation only.
static func is_valid_table_name(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var text := String(value)
	if text.length() < 1 or text.length() > TABLE_NAME_MAX_LENGTH:
		return false
	if text.strip_edges() != text:
		return false
	for index: int in text.length():
		var code := text.unicode_at(index)
		if code <= 0x1F or code == 0x7F:
			return false
	return true


static func expect_auth_session(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("authentication")
	var record: Dictionary = value
	var access_token: Variant = record.get("access_token")
	if typeof(access_token) != TYPE_STRING or String(access_token).strip_edges() == "":
		return _invalid("authentication")
	var token_type: Variant = record.get("token_type")
	if typeof(token_type) != TYPE_STRING or String(token_type).to_lower() != "bearer":
		return _invalid("authentication")
	var user_value: Variant = record.get("user")
	if not _is_record(user_value):
		return _invalid("authentication")
	var user_record: Dictionary = user_value
	var user_id := _id_field(user_record, "id")
	var display_name: Variant = user_record.get("display_name")
	if user_id == "" or typeof(display_name) != TYPE_STRING:
		return _invalid("authentication")
	var user := {"id": user_id, "display_name": String(display_name)}
	if user_record.has("username"):
		var username: Variant = user_record.get("username")
		if username != null and typeof(username) != TYPE_STRING:
			return _invalid("authentication")
		user["username"] = username
	var session := {
		"access_token": String(access_token),
		"token_type": String(token_type),
		"user": user,
	}
	if record.has("expires_at"):
		var expires_at: Variant = record.get("expires_at")
		if expires_at != null and typeof(expires_at) != TYPE_STRING:
			return _invalid("authentication")
		session["expires_at"] = expires_at
	return _ok(session)


static func expect_protocol_info(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("protocol")
	var record: Dictionary = value
	var wire: Variant = record.get("wire_version")
	if typeof(wire) != TYPE_INT and typeof(wire) != TYPE_FLOAT:
		return _invalid("protocol")
	if typeof(wire) == TYPE_FLOAT and not is_equal_approx(float(wire), floor(float(wire))):
		return _invalid("protocol")
	var wire_version := int(wire)
	if wire_version < 1:
		return _invalid("protocol")
	var contract_version: Variant = record.get("contract_version")
	if typeof(contract_version) != TYPE_STRING:
		return _invalid("protocol")
	var game_types_value: Variant = record.get("game_types")
	if typeof(game_types_value) != TYPE_ARRAY:
		return _invalid("protocol")
	var game_types: Array = game_types_value
	if game_types.is_empty():
		return _invalid("protocol")
	var normalized_types: Array = []
	for game_type: Variant in game_types:
		if not _is_game_type(game_type):
			return _invalid("protocol")
		normalized_types.append(String(game_type))
	return _ok(
		{
			"wire_version": wire_version,
			"contract_version": String(contract_version),
			"game_types": normalized_types,
		}
	)


static func expect_table_view(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("table")
	var record: Dictionary = value
	var table_id := _id_field(record, "table_id")
	var name_value: Variant = record.get("name")
	var public_id := _id_field(record, "public_id")
	var organizer_id := _id_field(record, "organizer_id")
	var status: Variant = record.get("status")
	if (
		table_id == ""
		or not is_valid_table_name(name_value)
		or public_id == ""
		or organizer_id == ""
		or typeof(status) != TYPE_STRING
		or not TABLE_STATUSES.has(status)
	):
		return _invalid("table")
	if not record.has("members") or typeof(record.get("members")) != TYPE_ARRAY:
		return _invalid("table")
	var members_value: Array = record.get("members")
	if members_value.is_empty():
		return _invalid("table")
	var members: Array = []
	for member_value: Variant in members_value:
		if not _is_record(member_value):
			return _invalid("table")
		var member_record: Dictionary = member_value
		var participant_id := _id_field(member_record, "participant_id")
		var role: Variant = member_record.get("role")
		if participant_id == "" or typeof(role) != TYPE_STRING or not MEMBER_ROLES.has(role):
			return _invalid("table")
		var member := {"participant_id": participant_id, "role": String(role)}
		if member_record.has("display_name"):
			var display_name: Variant = member_record.get("display_name")
			if typeof(display_name) != TYPE_STRING:
				return _invalid("table")
			member["display_name"] = String(display_name)
		if member_record.has("username"):
			var username: Variant = member_record.get("username")
			if username != null and typeof(username) != TYPE_STRING:
				return _invalid("table")
			member["username"] = username
		members.append(member)
	if not record.has("current_game_id"):
		return _invalid("table")
	var current_game: Variant = record.get("current_game_id")
	if current_game != null and not _is_id(current_game):
		return _invalid("table")
	return _ok(
		{
			"table_id": table_id,
			"name": String(name_value),
			"public_id": public_id,
			"status": String(status),
			"organizer_id": organizer_id,
			"members": members,
			"current_game_id": current_game,
		}
	)


static func expect_table_list(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("table list")
	var record: Dictionary = value
	var tables_value: Variant = record.get("tables")
	if typeof(tables_value) != TYPE_ARRAY:
		return _invalid("table list")
	var tables: Array = []
	for item: Variant in tables_value:
		var checked := expect_table_view(item)
		if not checked.ok:
			return _invalid("table list")
		tables.append(checked.value)
	return _ok({"tables": tables})


static func expect_invitation(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("invitation")
	var record: Dictionary = value
	var invitation_id := _id_field(record, "invitation_id")
	var table_id := _id_field(record, "table_id")
	var token := _id_field(record, "token")
	if invitation_id == "" or table_id == "" or token == "":
		return _invalid("invitation")
	return _ok({"invitation_id": invitation_id, "table_id": table_id, "token": token})


static func expect_invitation_list(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("invitation list")
	var record: Dictionary = value
	if typeof(record.get("invitations")) != TYPE_ARRAY:
		return _invalid("invitation list")
	var invitations: Array = []
	for item: Variant in record.get("invitations"):
		var checked := expect_invitation(item)
		if not checked.ok:
			return _invalid("invitation list")
		invitations.append(checked.value)
	return _ok({"invitations": invitations})


static func expect_game_view(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("game")
	var record: Dictionary = value
	var game_id := _id_field(record, "game_id")
	var table_id := _id_field(record, "table_id")
	var game_type_value: Variant = record.get("game_type")
	var status: Variant = record.get("status")
	if (
		game_id == ""
		or table_id == ""
		or not _is_game_type(game_type_value)
		or typeof(status) != TYPE_STRING
		or not GAME_STATUSES.has(status)
	):
		return _invalid("game")
	var game_type := String(game_type_value)
	var you_value: Variant = record.get("you")
	if not _is_record(you_value):
		return _invalid("game")
	var you_record: Dictionary = you_value
	var you_id := _id_field(you_record, "participant_id")
	var you_role: Variant = you_record.get("role")
	if you_id == "" or typeof(you_role) != TYPE_STRING or not GAME_ROLES.has(you_role):
		return _invalid("game")
	if typeof(record.get("players")) != TYPE_ARRAY:
		return _invalid("game")
	var players: Array = []
	var is_rps := game_type == RPS_GAME_TYPE
	for player_value: Variant in record.get("players"):
		if not _is_record(player_value):
			return _invalid("game")
		var player_record: Dictionary = player_value
		var participant_id := _id_field(player_record, "participant_id")
		if participant_id == "":
			return _invalid("game")
		if not is_rps:
			players.append({"participant_id": participant_id})
			continue
		var submitted: Variant = player_record.get("submitted")
		if typeof(submitted) != TYPE_BOOL or not player_record.has("choice"):
			return _invalid("game")
		var choice: Variant = player_record.get("choice")
		if choice != null and (typeof(choice) != TYPE_STRING or not RPS_CHOICES.has(choice)):
			return _invalid("game")
		(
			players
			. append(
				{
					"participant_id": participant_id,
					"submitted": bool(submitted),
					"choice": choice,
				}
			)
		)
	return _ok(
		{
			"game_id": game_id,
			"table_id": table_id,
			"game_type": game_type,
			"status": String(status),
			"you": {"participant_id": you_id, "role": String(you_role)},
			"players": players,
		}
	)


static func expect_rps_game_view(value: Variant) -> Dictionary:
	var checked := expect_game_view(value)
	if not checked.ok or str(checked.value.get("game_type", "")) != RPS_GAME_TYPE:
		return _invalid("game")
	return checked


static func expect_game_list(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("game list")
	var record: Dictionary = value
	if typeof(record.get("games")) != TYPE_ARRAY:
		return _invalid("game list")
	var games: Array = []
	for summary_value: Variant in record.get("games"):
		if not _is_record(summary_value):
			return _invalid("game list")
		var summary: Dictionary = summary_value
		var game_id := _id_field(summary, "game_id")
		var game_type_value: Variant = summary.get("game_type")
		var status: Variant = summary.get("status")
		if (
			game_id == ""
			or not _is_game_type(game_type_value)
			or typeof(status) != TYPE_STRING
			or not GAME_STATUSES.has(status)
		):
			return _invalid("game list")
		var game_type := String(game_type_value)
		if typeof(summary.get("player_ids")) != TYPE_ARRAY:
			return _invalid("game list")
		var player_ids: Array = []
		for player_id: Variant in summary.get("player_ids"):
			if not _is_id(player_id):
				return _invalid("game list")
			player_ids.append(String(player_id))
		(
			games
			. append(
				{
					"game_id": game_id,
					"game_type": game_type,
					"status": String(status),
					"player_ids": player_ids,
				}
			)
		)
	return _ok({"games": games})
