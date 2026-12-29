class_name SymposionApp
extends RefCounted

## Client state and user intentions for the Symposion `/v1` wire protocol.
## The app never computes permissions, winners or outcomes: it renders the
## recipient-specific state returned by the authoritative server.

signal changed

var bridge: BrowserBridge
var transport: Object
var config: ClientConfig
var config_error := ""
var auth_channel: AuthChannel
var client: ContractClient

var session: Dictionary = {}
var protocol_info: Dictionary = {}
var table: Dictionary = {}
var game: Dictionary = {}
var invitation_token := ""

var screen_kind := "loading"
var screen_title := ""
var screen_message := ""
var notice := ""
var poll_error := ""
var invite_value := ""
var busy := false

var _polling := false
var _launch_invite_token := ""
var _launch_invite_public_id := ""
var _launch_token_loaded := false


func _init(
	p_bridge: BrowserBridge, p_transport: Object, p_auth_channel: AuthChannel = null
) -> void:
	bridge = p_bridge
	transport = p_transport
	var config_result := ClientConfig.from_bridge(bridge)
	if config_result.ok:
		config = config_result.config
	else:
		config = ClientConfig.default_config()
		config_error = config_result.message
	var effective_server_url := config.server_url
	if effective_server_url == "":
		effective_server_url = bridge.origin()
	client = ContractClient.new(transport, effective_server_url)
	if p_auth_channel != null:
		auth_channel = p_auth_channel
	else:
		auth_channel = TelegramIntegration.new(bridge, transport, effective_server_url)


func start() -> void:
	await _boot()


func retry_boot() -> void:
	await _boot()


func retry_auth() -> void:
	var init_data := auth_channel.init_data()
	if init_data == "":
		_set_auth("Open this page inside Telegram to sign in.")
		return
	_set_screen("loading", "", "")
	if await _authenticate(init_data, true):
		await resolve_route()


func resolve_route() -> void:
	if session.is_empty():
		_set_auth("")
		return
	var launch_token := _launch_invite_token
	var launch_public_id := _launch_invite_public_id
	_launch_invite_token = ""
	_launch_invite_public_id = ""
	var route := ClientRouter.parse_route(bridge.current_path())
	var route_name := str(route.get("name", "not_found"))
	if route_name == "home" and launch_token != "":
		await _join_table(launch_token, launch_public_id)
		return
	match route_name:
		"home":
			_set_screen("home", "", "")
		"join":
			await _join_table(str(route.get("code", "")), str(route.get("public_id", "")))
		"table":
			await _load_table(str(route.get("id", "")))
		_:
			_set_screen("not_found", "", "")


func _join_table(token: String, public_id: String = "") -> void:
	var display := public_id if public_id != "" else token
	_set_screen("joining", display, "")
	var result: ContractResult = await client.accept_invitation(token)
	if not result.ok:
		if _handle_unauthorized(result):
			return
		_set_screen("join_error", display, _error_message(result))
		return
	var table_id := str(result.data.get("table_id", ""))
	bridge.replace_path(ClientRouter.table_path(table_id))
	await _load_table(table_id)


func _load_table(table_id: String) -> void:
	table = {}
	game = {}
	invitation_token = ""
	busy = false
	notice = ""
	poll_error = ""
	_set_screen("loading", "", "")
	var table_result: ContractResult = await client.get_table(table_id)
	if not table_result.ok:
		if _handle_unauthorized(table_result):
			return
		_set_fatal("Cannot load table", _error_message(table_result))
		return
	table = table_result.data
	var game_result: ContractResult = await _fetch_visible_game(table, {})
	if not game_result.ok:
		if _handle_unauthorized(game_result):
			return
		_set_fatal("Cannot load table", _error_message(game_result))
		return
	game = game_result.data
	if _is_organizer() and str(table.get("status", "")) == "open":
		var invites_result: ContractResult = await client.list_invitations(table_id)
		if not invites_result.ok:
			if _handle_unauthorized(invites_result):
				return
		else:
			var invites: Array = invites_result.data.get("invitations", [])
			if not invites.is_empty():
				invitation_token = str(invites[invites.size() - 1].get("token", ""))
	busy = false
	notice = ""
	poll_error = ""
	_set_screen("table", "", "")


func poll() -> void:
	if _polling or busy or screen_kind != "table" or table.is_empty():
		return
	_polling = true
	await _poll_inner()
	_polling = false


func create_table() -> void:
	if busy:
		return
	busy = true
	if screen_kind == "home":
		notice = ""
		emit_signal("changed")
	var result: ContractResult = await client.create_table()
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		invite_value = ""
		_set_screen("home", "", _error_message(result))
		return
	var table_id := str(result.data.get("table_id", ""))
	bridge.push_path(ClientRouter.table_path(table_id))
	await _load_table(table_id)


func enter_invite_code(input: String) -> void:
	var target := ClientRouter.extract_invite_target(input)
	var code := str(target.get("code", ""))
	if code == "":
		invite_value = input
		_set_screen("home", "", "Enter a valid invite link or code.")
		return
	invite_value = ""
	notice = ""
	bridge.push_path(ClientRouter.invite_path(code, str(target.get("public_id", ""))))
	await resolve_route()


func navigate_home() -> void:
	bridge.push_path("/")
	await resolve_route()


## Leaves the table as a non-organizer member and navigates home only on success.
func leave_table() -> void:
	if busy or table.is_empty() or _is_organizer() or str(table.get("status", "")) != "open":
		return
	var participant_id := self_participant_id()
	if participant_id == "":
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.remove_member(table_id, participant_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	if not table.is_empty() and str(table.get("table_id", "")) != table_id:
		return
	table = {}
	game = {}
	invitation_token = ""
	notice = ""
	poll_error = ""
	await navigate_home()


## Closes the table as the organizer and refreshes the server-cancelled game state.
func close_table() -> void:
	if busy or table.is_empty() or not _is_organizer():
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.close_table(table_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	table = result.data
	invitation_token = ""
	var game_result: ContractResult = await _fetch_visible_game(table, {})
	if not game_result.ok:
		if _handle_unauthorized(game_result):
			return
		game = {}
		notice = _error_message(game_result)
		emit_signal("changed")
		return
	game = game_result.data
	notice = ""
	poll_error = ""
	emit_signal("changed")


func create_invitation() -> void:
	if busy or table.is_empty() or not _is_organizer() or str(table.get("status", "")) != "open":
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.create_invitation(table_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	invitation_token = str(result.data.get("token", ""))
	notice = ""
	emit_signal("changed")


func rename_table(table_name: String) -> void:
	if busy or table.is_empty() or not _is_organizer() or str(table.get("status", "")) != "open":
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.rename_table(table_id, table_name)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	table = result.data
	notice = ""
	emit_signal("changed")


func create_game(game_type: String) -> void:
	if busy or table.is_empty() or not _is_organizer() or str(table.get("status", "")) != "open":
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.create_game(table_id, game_type)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func join_game() -> void:
	if (
		busy
		or table.is_empty()
		or game.is_empty()
		or str(game.get("status", "")) != "open"
		or str(game.get("you", {}).get("role", "")) != "observer"
	):
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.join_game(table_id, game_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func start_game() -> void:
	if (
		busy
		or table.is_empty()
		or game.is_empty()
		or not _is_organizer()
		or str(game.get("status", "")) != "open"
	):
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.start_game(table_id, game_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func reveal_game() -> void:
	if (
		busy
		or table.is_empty()
		or game.is_empty()
		or not _is_organizer()
		or str(game.get("game_type", "")) != ContractProtocol.RPS_GAME_TYPE
		or str(game.get("status", "")) != "active"
	):
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.reveal_game(table_id, game_id)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func choose(choice: String) -> void:
	if (
		busy
		or table.is_empty()
		or game.is_empty()
		or str(game.get("game_type", "")) != ContractProtocol.RPS_GAME_TYPE
		or str(game.get("status", "")) != "active"
		or str(game.get("you", {}).get("role", "")) != "player"
	):
		return
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.submit_choice(table_id, game_id, choice)
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
		notice = _error_message(result)
		emit_signal("changed")
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func _handle_unauthorized(result: ContractResult) -> bool:
	if result.status != 401:
		return false
	session = {}
	client.set_token("")
	SessionStore.clear_session(bridge)
	table = {}
	game = {}
	invitation_token = ""
	busy = false
	poll_error = ""
	_set_auth("Your session expired. Open this page in Telegram to sign in again.")
	return true


func _error_message(result: ContractResult) -> String:
	if result.status == 409:
		return ContractProtocol.conflict_message(result.reason, result.message)
	if result.message != "":
		return result.message
	return "Something went wrong. Please try again."


func invite_url() -> String:
	if invitation_token == "":
		return ""
	return (
		ClientConfig
		. build_invite_url(
			bridge.origin(),
			invitation_token,
			config.telegram_app_url,
			str(table.get("public_id", "")),
		)
	)


func self_participant_id() -> String:
	var user: Variant = session.get("user", {})
	if typeof(user) != TYPE_DICTIONARY:
		return ""
	return str(user.get("id", ""))


func self_player() -> Dictionary:
	if game.is_empty():
		return {}
	var me := self_participant_id()
	for player: Variant in game.get("players", []):
		if typeof(player) == TYPE_DICTIONARY and str(player.get("participant_id", "")) == me:
			return player
	return {}


func supported_game_types() -> Array:
	var supported: Array = []
	for game_type: Variant in protocol_info.get("game_types", []):
		if game_type == ContractProtocol.RPS_GAME_TYPE:
			supported.append(game_type)
	return supported


func _boot() -> void:
	table = {}
	game = {}
	invitation_token = ""
	busy = false
	notice = ""
	poll_error = ""
	invite_value = ""
	_set_screen("loading", "", "")
	if config_error != "":
		_set_fatal("Configuration error", config_error)
		return
	auth_channel.activate()
	if not _launch_token_loaded:
		_launch_invite_token = auth_channel.launch_invite_token()
		_launch_invite_public_id = auth_channel.launch_invite_public_id()
		_launch_token_loaded = true
	session = SessionStore.load_session(bridge)
	client.set_token(str(session.get("access_token", "")))
	var protocol_result: ContractResult = await client.protocol()
	if not protocol_result.ok:
		_set_fatal("Cannot reach the server", _error_message(protocol_result))
		return
	protocol_info = protocol_result.data
	var compatibility := ContractProtocol.check_protocol(
		protocol_info, ContractProtocol.WIRE_VERSION
	)
	if not compatibility.compatible:
		_set_fatal("Incompatible server protocol", str(compatibility.message))
		return
	if not protocol_info.get("game_types", []).has(ContractProtocol.RPS_GAME_TYPE):
		_set_fatal(
			"Unsupported server",
			"The server does not advertise the rock_paper_scissors reference game.",
		)
		return
	if session.is_empty():
		var init_data := auth_channel.init_data()
		if init_data != "":
			if not await _authenticate(init_data, true):
				return
	if session.is_empty():
		_set_auth("")
		return
	await resolve_route()


func _authenticate(init_data: String, render_failure: bool) -> bool:
	var result: ContractResult = await auth_channel.authenticate(init_data)
	if result.ok:
		session = result.data
		client.set_token(str(session.get("access_token", "")))
		SessionStore.save_session(bridge, session)
		return true
	if render_failure:
		_set_auth(_error_message(result))
	return false


func _fetch_visible_game(current_table: Dictionary, previous_game: Dictionary) -> ContractResult:
	var current_game_id: Variant = current_table.get("current_game_id")
	var table_id := str(current_table.get("table_id", ""))
	if typeof(current_game_id) == TYPE_STRING and current_game_id != "":
		return await client.get_game(table_id, current_game_id)
	var list_result: ContractResult = await client.list_games(table_id)
	if not list_result.ok:
		return list_result
	var games: Array = list_result.data.get("games", [])
	if games.is_empty():
		return ContractResult.success(200, {})
	var last: Dictionary = games[games.size() - 1]
	if (
		not previous_game.is_empty()
		and str(previous_game.get("game_id", "")) == str(last.get("game_id", ""))
		and str(previous_game.get("status", "")) == str(last.get("status", ""))
	):
		return ContractResult.success(200, previous_game)
	return await client.get_game(table_id, str(last.get("game_id", "")))


func _poll_inner() -> void:
	var table_id := str(table.get("table_id", ""))
	var table_result: ContractResult = await client.get_table(table_id)
	if not table_result.ok:
		if _handle_unauthorized(table_result):
			return
		_update_poll_error(_error_message(table_result))
		return
	if screen_kind != "table" or str(table.get("table_id", "")) != table_id:
		return
	var game_result: ContractResult = await _fetch_visible_game(table_result.data, game)
	if not game_result.ok:
		if _handle_unauthorized(game_result):
			return
		_update_poll_error(_error_message(game_result))
		return
	var new_table: Dictionary = table_result.data
	var new_game: Dictionary = game_result.data
	var changed_state := new_table != table or new_game != game
	var had_error := poll_error != ""
	table = new_table
	game = new_game
	poll_error = ""
	if changed_state or had_error:
		emit_signal("changed")


func _update_poll_error(message: String) -> void:
	if screen_kind == "table" and poll_error != message:
		poll_error = message
		emit_signal("changed")


func _refresh_table_quietly(table_id: String) -> bool:
	var table_result: ContractResult = await client.get_table(table_id)
	if not table_result.ok:
		_handle_unauthorized(table_result)
		return false
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return false
	var game_result: ContractResult = await _fetch_visible_game(table_result.data, game)
	if not game_result.ok:
		_handle_unauthorized(game_result)
		return false
	table = table_result.data
	game = game_result.data
	poll_error = ""
	return true


func _apply_game(new_game: Dictionary) -> void:
	game = new_game
	if table.is_empty():
		return
	var status := str(game.get("status", ""))
	if status == "open" or status == "active":
		table["current_game_id"] = str(game.get("game_id", ""))
	else:
		table["current_game_id"] = null


func _is_organizer() -> bool:
	if table.is_empty() or session.is_empty():
		return false
	return str(table.get("organizer_id", "")) == self_participant_id()


func _set_screen(kind: String, title: String, message: String) -> void:
	screen_kind = kind
	screen_title = title
	screen_message = message
	emit_signal("changed")


func _set_fatal(title: String, message: String) -> void:
	_set_screen("fatal", title, message)


func _set_auth(message: String) -> void:
	_set_screen("auth", "", message)
