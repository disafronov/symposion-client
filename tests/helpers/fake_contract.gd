extends RefCounted

## In-memory `/v1` contract server for client tests. It mirrors the published
## protocol: table/game-session/RPS layers, table names and public identifiers,
## explicit game_type discrimination, two or more RPS players, private choices,
## explicit organizer reveal to generic `completed` status, and no winner
## calculation.

const USERS := {
	"pt-alice": {"display_name": "Alice", "username": "alice_w", "init_data": "init-alice"},
	"pt-bob": {"display_name": "Bob", "username": "bob_tg", "init_data": "init-bob"},
	"pt-carol": {"display_name": "Carol", "username": null, "init_data": "init-carol"},
	"pt-dave": {"display_name": "Dave", "init_data": "init-dave"},
}
const PUBLIC_IDS: Array[String] = ["A7F2", "B8C3", "C9D4"]

var wire_version := 1
var contract_version := "1.1.0"
var game_types: Array = ["rock_paper_scissors"]
var users: Dictionary = USERS.duplicate(true)
var requests: Array = []
var tables: Dictionary = {}
var tokens: Dictionary = {}
var forced_failure: ContractResult = null
var forced_failure_suffix := ""
var before_response: Callable
var _table_counter := 0
var _game_counter := 0
var _invitation_counter := 0


# gdlint: disable = max-returns
func request_json(
	method: String, url: String, body: Variant = null, token: String = ""
) -> ContractResult:
	(
		requests
		. append(
			{
				"method": method,
				"url": url,
				"body": body.duplicate(true) if typeof(body) == TYPE_DICTIONARY else body,
				"token": token,
			}
		)
	)
	if before_response.is_valid():
		before_response.call(method, url)
	if (
		forced_failure != null
		and (forced_failure_suffix == "" or url.ends_with(forced_failure_suffix))
	):
		return forced_failure
	var path := _path_of(url)
	if path == "/api/v1/auth/telegram" and method == "POST":
		return _auth_telegram(body)
	if path == "/v1/protocol" and method == "GET":
		return (
			ContractResult
			. success(
				200,
				{
					"wire_version": wire_version,
					"contract_version": contract_version,
					"game_types": game_types.duplicate(),
				},
			)
		)
	if not path.begins_with("/v1/"):
		return _failure(404, "not_found", "No matching resource was found.")
	var user_id := _user_from_token(token)
	if user_id == "":
		return _failure(401, "unauthenticated", "A valid bearer token is required.")

	var route := _segments(path).slice(1)
	if method == "POST" and route == ["invitations", "accept"]:
		return _accept_invitation(user_id, _body_dict(body))
	if route.is_empty() or route[0] != "tables":
		return _failure(404, "not_found", "No matching resource was found.")
	if method == "POST" and route == ["tables"]:
		return _create_table(user_id)
	if method == "GET" and route == ["tables"]:
		return _list_tables(user_id)
	if route.size() < 2:
		return _failure(404, "not_found", "No matching resource was found.")
	var table_id := str(route[1])
	var table: Dictionary = tables.get(table_id, {})
	if table.is_empty():
		return _failure(404, "not_found", "No matching resource was found.")

	if route.size() == 2 and method == "GET":
		if not _is_member(table, user_id):
			return _failure(403, "not_a_member", "Requester is not a member of this table.")
		return ContractResult.success(200, _table_view(table))
	if route.size() == 3 and route[2] == "close" and method == "POST":
		if not _is_member(table, user_id):
			return _failure(403, "not_a_member", "Requester is not a member of this table.")
		if table.organizer_id != user_id:
			return _failure(
				403, "not_organizer", "Only the table organizer may perform this operation."
			)
		_close_table(table)
		return ContractResult.success(200, _table_view(table))
	if route.size() == 4 and route[2] == "members" and method == "DELETE":
		return _remove_member(table, user_id, str(route[3]))
	if route.size() == 3 and route[2] == "invitations":
		if not _is_member(table, user_id):
			return _failure(403, "not_a_member", "Requester is not a member of this table.")
		if table.organizer_id != user_id:
			return _failure(
				403, "not_organizer", "Only the table organizer may perform this operation."
			)
		if method == "GET":
			var active: Array = []
			for invitation: Dictionary in table.invitations:
				active.append(invitation.duplicate())
			return ContractResult.success(200, {"invitations": active})
		if method == "POST":
			if table.status == "closed":
				return _failure(409, "conflict", "The table is closed.", "table_closed")
			return ContractResult.success(201, _create_invitation(table))
	if not _is_member(table, user_id):
		return _failure(403, "not_a_member", "Requester is not a member of this table.")
	if route.size() == 3 and route[2] == "rename" and method == "POST":
		if table.organizer_id != user_id:
			return _failure(
				403, "not_organizer", "Only the table organizer may perform this operation."
			)
		var rename_payload := _body_dict(body)
		var name_value: Variant = rename_payload.get("name")
		if not ContractValidate.is_valid_table_name(name_value):
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		if table.status == "closed":
			return _failure(409, "conflict", "The table is closed.", "table_closed")
		table.name = String(name_value)
		return ContractResult.success(200, _table_view(table))
	if route.size() == 3 and route[2] == "games":
		if method == "GET":
			var summaries: Array = []
			for game: Dictionary in table.games:
				summaries.append(_game_summary(game))
			return ContractResult.success(200, {"games": summaries})
		if method == "POST":
			return _create_game(table, user_id, _body_dict(body))
	if route.size() >= 4 and route[2] == "games":
		var game_id := str(route[3])
		var game := _find_game(table, game_id)
		if game.is_empty():
			return _failure(404, "not_found", "No matching resource was found.")
		if route.size() == 4 and method == "GET":
			return ContractResult.success(200, _game_view(table, game, user_id))
		if route.size() == 5 and route[4] == "players" and method == "POST":
			if game.status != "open":
				return _failure(
					409,
					"conflict",
					"The game status does not allow this operation.",
					"game_state_invalid"
				)
			if not game.player_ids.has(user_id):
				game.player_ids.append(user_id)
			return ContractResult.success(200, _game_view(table, game, user_id))
		if route.size() == 5 and route[4] == "start" and method == "POST":
			if table.organizer_id != user_id:
				return _failure(
					403, "not_organizer", "Only the table organizer may perform this operation."
				)
			if game.status != "open":
				return _failure(
					409,
					"conflict",
					"The game status does not allow this operation.",
					"game_state_invalid"
				)
			if game.player_ids.size() < 2:
				return _failure(
					409, "conflict", "The game does not have enough players.", "not_enough_players"
				)
			game.status = "active"
			return ContractResult.success(200, _game_view(table, game, user_id))
		if route.size() == 5 and route[4] == "actions" and method == "POST":
			if not game.player_ids.has(user_id):
				return _failure(403, "not_a_player", "Requester is not a player in this game.")
			var payload := _body_dict(body)
			var action: Variant = payload.get("action")
			var choice: Variant = payload.get("choice")
			if (
				game.game_type != ContractProtocol.RPS_GAME_TYPE
				or payload.get("game_type") != ContractProtocol.RPS_GAME_TYPE
				or action != "choose"
				or typeof(choice) != TYPE_STRING
				or not ContractProtocol.RPS_CHOICES.has(choice)
			):
				return _failure(
					400, "invalid_request", "The request body does not satisfy the schema."
				)
			if game.status != "active":
				return _failure(
					409,
					"conflict",
					"The game status does not allow this operation.",
					"game_state_invalid"
				)
			if game.choices.has(user_id):
				if game.choices[user_id] != choice:
					return _failure(
						409,
						"conflict",
						"The player already submitted a different choice.",
						"choice_locked"
					)
				return ContractResult.success(200, _game_view(table, game, user_id))
			game.choices[user_id] = choice
			return ContractResult.success(200, _game_view(table, game, user_id))
		if route.size() == 5 and route[4] == "reveal" and method == "POST":
			if table.organizer_id != user_id:
				return _failure(
					403, "not_organizer", "Only the table organizer may perform this operation."
				)
			if game.game_type != ContractProtocol.RPS_GAME_TYPE:
				return _failure(400, "invalid_request", "The requested game type is not supported.")
			if game.status != "active":
				return _failure(
					409,
					"conflict",
					"The game status does not allow this operation.",
					"game_state_invalid"
				)
			for player_id: String in game.player_ids:
				if not game.choices.has(player_id):
					return _failure(
						409,
						"conflict",
						"Not every player has submitted a choice.",
						"not_all_submitted"
					)
			game.status = "completed"
			return ContractResult.success(200, _game_view(table, game, user_id))
		if route.size() == 5 and route[4] == "cancel" and method == "POST":
			if table.organizer_id != user_id:
				return _failure(
					403, "not_organizer", "Only the table organizer may perform this operation."
				)
			if game.status != "open" and game.status != "active":
				return _failure(
					409,
					"conflict",
					"The game status does not allow this operation.",
					"game_state_invalid"
				)
			game.status = "cancelled"
			return ContractResult.success(200, _game_view(table, game, user_id))
	return _failure(404, "not_found", "No matching resource was found.")


# gdlint: enable = max-returns
func session_for(user_id: String) -> Dictionary:
	var user: Dictionary = users.get(user_id, {})
	return {
		"access_token": token_for(user_id),
		"token_type": "Bearer",
		"expires_at": "2099-01-01T00:00:00Z",
		"user":
		{
			"id": user_id,
			"display_name": str(user.get("display_name", user_id)),
			"username": "",
		},
	}


func token_for(user_id: String) -> String:
	return "token-%s" % user_id


func api(method: String, path: String, token: String = "", body: Variant = null) -> ContractResult:
	return request_json(method, "https://server.test" + path, body, token)


func create_invitation_direct(table_id: String, actor_id: String) -> String:
	var table: Dictionary = tables.get(table_id, {})
	if table.is_empty() or table.organizer_id != actor_id:
		return ""
	var invitation := _create_invitation(table)
	return str(invitation.get("token", ""))


func game_count() -> int:
	return _game_counter


func rename_user(user_id: String, display_name: String) -> void:
	if users.has(user_id):
		users[user_id]["display_name"] = display_name


func _auth_telegram(body: Variant) -> ContractResult:
	var payload := _body_dict(body)
	var init_data: Variant = payload.get("init_data")
	if typeof(init_data) != TYPE_STRING:
		return _failure(401, "unauthorized", "Invalid Telegram init data.")
	for user_id: String in users:
		if str(users[user_id].get("init_data", "")) == init_data:
			return ContractResult.success(200, session_for(user_id))
	return _failure(401, "unauthorized", "Invalid Telegram init data.")


func _create_table(user_id: String) -> ContractResult:
	_table_counter += 1
	var public_ids_index := (_table_counter - 1) % PUBLIC_IDS.size()
	var table := {
		"table_id": "tbl-%d" % _table_counter,
		"name": "Table",
		"public_id": PUBLIC_IDS[public_ids_index],
		"status": "open",
		"organizer_id": user_id,
		"member_ids": [user_id],
		"invitations": [],
		"games": [],
	}
	tables[table.table_id] = table
	return ContractResult.success(201, _table_view(table))


func _list_tables(user_id: String) -> ContractResult:
	var listed: Array = []
	for table: Dictionary in tables.values():
		if table.status == "open" and _is_member(table, user_id):
			listed.append(_table_view(table))
	return ContractResult.success(200, {"tables": listed})


func _close_table(table: Dictionary) -> void:
	table.status = "closed"
	for invitation: Dictionary in table.invitations:
		tokens[str(invitation.token)]["revoked"] = true
	table.invitations = []
	for game: Dictionary in table.games:
		if game.status == "open" or game.status == "active":
			game.status = "cancelled"


func _remove_member(table: Dictionary, requester_id: String, target_id: String) -> ContractResult:
	var error := _member_removal_error(table, requester_id, target_id)
	if not error.is_empty():
		return _failure(
			int(error.get("status", 400)),
			str(error.get("code", "invalid_request")),
			str(error.get("message", "")),
			str(error.get("reason", "")),
		)
	table.member_ids.erase(target_id)
	for game: Dictionary in table.games:
		if game.status == "open" and game.player_ids.has(target_id):
			game.player_ids.erase(target_id)
			game.choices.erase(target_id)
	return ContractResult.success(204, {})


func _member_removal_error(
	table: Dictionary, requester_id: String, target_id: String
) -> Dictionary:
	var is_organizer: bool = table.organizer_id == requester_id
	var error := {}
	if not _is_member(table, requester_id):
		error = {
			"status": 403,
			"code": "not_a_member",
			"message": "Requester is not a member of this table.",
		}
	elif requester_id != target_id and not is_organizer:
		error = {
			"status": 403,
			"code": "not_organizer",
			"message": "Only the table organizer may perform this operation.",
		}
	elif requester_id == target_id and is_organizer:
		error = {
			"status": 409,
			"code": "conflict",
			"message": "The organizer must close the table instead of leaving.",
			"reason": "organizer_must_close",
		}
	elif table.status == "closed":
		error = {
			"status": 409,
			"code": "conflict",
			"message": "The table is closed.",
			"reason": "table_closed",
		}
	elif not table.member_ids.has(target_id):
		error = {"status": 404, "code": "not_found", "message": "No matching resource was found."}
	else:
		for game: Dictionary in table.games:
			if game.status == "active" and game.player_ids.has(target_id):
				error = {
					"status": 409,
					"code": "conflict",
					"message": "The member is playing an active game.",
					"reason": "active_game_member",
				}
				break
	return error


func _create_invitation(table: Dictionary) -> Dictionary:
	_invitation_counter += 1
	var invitation := {
		"invitation_id": "inv-%d" % _invitation_counter,
		"table_id": table.table_id,
		"token": "invite-token-%d" % _invitation_counter,
	}
	table.invitations.append(invitation)
	tokens[str(invitation.token)] = {"table_id": table.table_id, "revoked": false}
	return invitation


func _accept_invitation(user_id: String, payload: Dictionary) -> ContractResult:
	var token_value: Variant = payload.get("token")
	if typeof(token_value) != TYPE_STRING or token_value == "":
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	if not tokens.has(token_value):
		return _failure(404, "not_found", "No matching resource was found.")
	var token_record: Dictionary = tokens[token_value]
	var table: Dictionary = tables.get(str(token_record.get("table_id", "")), {})
	if table.is_empty():
		return _failure(404, "not_found", "No matching resource was found.")
	if table.status == "closed":
		return _failure(409, "conflict", "The table is closed.", "table_closed")
	if bool(token_record.get("revoked", false)):
		return _failure(404, "not_found", "No matching resource was found.")
	if not table.member_ids.has(user_id):
		table.member_ids.append(user_id)
	return ContractResult.success(200, _table_view(table))


func _create_game(table: Dictionary, user_id: String, payload: Dictionary) -> ContractResult:
	if table.organizer_id != user_id:
		return _failure(
			403, "not_organizer", "Only the table organizer may perform this operation."
		)
	if table.status == "closed":
		return _failure(409, "conflict", "The table is closed.", "table_closed")
	var game_type: Variant = payload.get("game_type")
	if typeof(game_type) != TYPE_STRING or not game_types.has(game_type):
		return _failure(400, "invalid_request", "The requested game type is not supported.")
	for existing: Dictionary in table.games:
		if existing.status == "open" or existing.status == "active":
			return _failure(
				409,
				"conflict",
				"A game is already open or active at this table.",
				"game_in_progress"
			)
	_game_counter += 1
	var new_game := {
		"game_id": "game-%d" % _game_counter,
		"table_id": table.table_id,
		"game_type": str(game_type),
		"status": "open",
		"player_ids": [],
		"choices": {},
	}
	table.games.append(new_game)
	return ContractResult.success(201, _game_view(table, new_game, user_id))


func _find_game(table: Dictionary, game_id: String) -> Dictionary:
	for game: Dictionary in table.games:
		if str(game.game_id) == game_id:
			return game
	return {}


func _table_view(table: Dictionary) -> Dictionary:
	var current_game: Variant = null
	for game: Dictionary in table.games:
		if game.status == "open" or game.status == "active":
			current_game = game.game_id
			break
	var members: Array = []
	for participant_id: String in table.member_ids:
		var member := {
			"participant_id": participant_id,
			"role": "organizer" if participant_id == table.organizer_id else "member",
		}
		var user: Dictionary = users.get(participant_id, {})
		if user.has("display_name"):
			member["display_name"] = str(user["display_name"])
		if user.has("username"):
			member["username"] = user["username"]
		members.append(member)
	return {
		"table_id": table.table_id,
		"name": table.name,
		"public_id": table.public_id,
		"status": table.status,
		"organizer_id": table.organizer_id,
		"members": members,
		"current_game_id": current_game,
	}


func _game_summary(game: Dictionary) -> Dictionary:
	return {
		"game_id": game.game_id,
		"game_type": game.game_type,
		"status": game.status,
		"player_ids": game.player_ids.duplicate(),
	}


func _game_view(table: Dictionary, game: Dictionary, viewer_id: String) -> Dictionary:
	var is_player: bool = game.player_ids.has(viewer_id)
	var players: Array = []
	if str(game.game_type) == ContractProtocol.RPS_GAME_TYPE:
		for participant_id: String in game.player_ids:
			var submitted: bool = game.choices.has(participant_id)
			var choice: Variant = null
			if game.status == "completed":
				submitted = true
				choice = game.choices.get(participant_id)
			elif (
				(game.status == "active" or game.status == "cancelled")
				and participant_id == viewer_id
				and submitted
			):
				choice = game.choices.get(participant_id)
			(
				players
				. append(
					{
						"participant_id": participant_id,
						"submitted": submitted,
						"choice": choice,
					}
				)
			)
	else:
		for participant_id: String in game.player_ids:
			players.append({"participant_id": participant_id})
	return {
		"game_id": game.game_id,
		"table_id": table.table_id,
		"game_type": game.game_type,
		"status": game.status,
		"you":
		{
			"participant_id": viewer_id,
			"role": "player" if is_player else "observer",
		},
		"players": players,
	}


func _is_member(table: Dictionary, user_id: String) -> bool:
	return table.member_ids.has(user_id)


func _user_from_token(token_value: String) -> String:
	if not token_value.begins_with("token-"):
		return ""
	var user_id := token_value.substr("token-".length())
	return user_id if users.has(user_id) else ""


func _path_of(url: String) -> String:
	var scheme_index := url.find("://")
	if scheme_index >= 0:
		var path_index := url.find("/", scheme_index + 3)
		if path_index < 0:
			return "/"
		return url.substr(path_index)
	return url


func _segments(path: String) -> Array[String]:
	var result: Array[String] = []
	for segment: String in path.split("/", false):
		result.append(segment.uri_decode())
	return result


func _body_dict(body: Variant) -> Dictionary:
	if typeof(body) == TYPE_DICTIONARY:
		return body
	return {}


func _failure(status: int, code: String, message: String, reason: String = "") -> ContractResult:
	return ContractResult.failure(status, code, message, reason)
