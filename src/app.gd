class_name SymposionApp
extends RefCounted

## Client state and user intentions for the Symposion `/v1` wire protocol.
## The app never computes permissions, winners or outcomes: it renders the
## recipient-specific state returned by the authoritative server.

signal changed

const MESSAGE_SESSION_EXPIRED := (
	"Your session expired. " + "Reopen this Mini App from Telegram to sign in again."
)
const MESSAGE_TELEGRAM_CREDENTIAL_INVALID := (
	"Telegram sign-in has expired or is no longer valid. "
	+ "Close and reopen this Mini App from Telegram to sign in again."
)
const MESSAGE_TELEGRAM_CREDENTIAL_MISSING := (
	"Telegram sign-in data is missing or has expired. "
	+ "Close and reopen this Mini App from Telegram to sign in again."
)
const MESSAGE_OPEN_IN_TELEGRAM := "Open this page inside Telegram to sign in."
const MESSAGE_TABLE_CLOSED := "This table is closed."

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
var my_tables: Array = []
var my_tables_loading := false
var my_tables_error := ""

var _my_tables_request := 0
var _polling := false
var _launch_invite_token := ""
var _launch_invite_public_id := ""
var _launch_token_loaded := false
var _state_epoch := 0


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
	var init_data := auth_channel.init_data().strip_edges()
	_clear_local_session()
	if init_data == "":
		if auth_channel.is_embedded():
			_set_auth(MESSAGE_TELEGRAM_CREDENTIAL_MISSING)
		else:
			_set_auth(MESSAGE_OPEN_IN_TELEGRAM)
		return
	_set_screen("loading", "", "")
	if await _authenticate(init_data, true):
		await resolve_route()


## Explicitly discards the stored bearer and account-specific state, then runs
## the boot and authentication flow again with the current credential.
func reset_session() -> void:
	_clear_local_session()
	await _boot()


func resolve_route() -> void:
	if session.is_empty():
		_set_auth("")
		return
	var route := ClientRouter.parse_route(bridge.current_path())
	var route_name := str(route.get("name", "not_found"))
	if route_name == "home":
		if _launch_invite_token != "":
			await _join_table(_launch_invite_token, _launch_invite_public_id, true)
			return
		await _show_home()
		return
	_clear_launch_invite()
	match route_name:
		"join":
			await _join_table(str(route.get("code", "")), str(route.get("public_id", "")))
		"table":
			await _load_table(str(route.get("id", "")))
		_:
			_set_screen("not_found", "", "")


func _show_home(message: String = "") -> void:
	my_tables = []
	my_tables_error = ""
	my_tables_loading = true
	_set_screen("home", "", message)
	await _load_my_tables()


## Refreshes the server-authoritative list of the user's open tables.
func refresh_my_tables() -> void:
	await _load_my_tables()


## Navigates directly to a table from the server-side listing without an invite.
func open_table(table_id: String) -> void:
	if table_id == "" or busy:
		return
	bridge.push_path(ClientRouter.table_path(table_id))
	await _load_table(table_id)


func _load_my_tables() -> void:
	var epoch := _state_epoch
	_my_tables_request += 1
	var request_id := _my_tables_request
	my_tables_loading = true
	my_tables_error = ""
	if screen_kind == "home":
		emit_signal("changed")
	var result: ContractResult = await client.list_tables()
	if epoch != _state_epoch or request_id != _my_tables_request:
		return
	my_tables_loading = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		my_tables = []
		my_tables_error = _error_message(result)
		if screen_kind == "home":
			emit_signal("changed")
		return
	my_tables = result.data.get("tables", [])
	if screen_kind == "home":
		emit_signal("changed")


func _join_table(token: String, public_id: String = "", from_launch: bool = false) -> void:
	var epoch := _state_epoch
	var display := public_id if public_id != "" else token
	_set_screen("joining", display, "")
	var result: ContractResult = await client.accept_invitation(token)
	if epoch != _state_epoch:
		return
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if from_launch:
			_clear_launch_invite()
		_set_screen("join_error", display, _error_message(result))
		return
	if from_launch:
		_clear_launch_invite()
	var table_id := str(result.data.get("table_id", ""))
	bridge.replace_path(ClientRouter.table_path(table_id))
	await _load_table(table_id)


# Session-epoch and unauthorized guards add early exits to asynchronous handlers.
# gdlint: disable = max-returns
func _load_table(table_id: String) -> void:
	var epoch := _state_epoch
	table = {}
	game = {}
	invitation_token = ""
	busy = false
	notice = ""
	poll_error = ""
	_set_screen("loading", "", "")
	var table_result: ContractResult = await client.get_table(table_id)
	if epoch != _state_epoch:
		return
	if not table_result.ok:
		if _handle_unauthorized(table_result):
			return
		_set_fatal("Cannot load table", _error_message(table_result))
		return
	if str(table_result.data.get("status", "")) == "closed":
		await _return_home_after_table_closed()
		return
	table = table_result.data
	var game_result: ContractResult = await _fetch_visible_game(table, {})
	if epoch != _state_epoch:
		return
	if not game_result.ok:
		if _handle_unauthorized(game_result):
			return
		_set_fatal("Cannot load table", _error_message(game_result))
		return
	game = game_result.data
	if _is_organizer() and str(table.get("status", "")) == "open":
		var invites_result: ContractResult = await client.list_invitations(table_id)
		if epoch != _state_epoch:
			return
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
	var epoch := _state_epoch
	_polling = true
	await _poll_inner(epoch)
	if epoch == _state_epoch:
		_polling = false


func create_table() -> void:
	if busy:
		return
	var epoch := _state_epoch
	busy = true
	if screen_kind == "home":
		notice = ""
		emit_signal("changed")
	var result: ContractResult = await client.create_table()
	if epoch != _state_epoch:
		return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.remove_member(table_id, participant_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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


## Closes the table as the organizer and returns to My tables.
func close_table() -> void:
	if busy or table.is_empty() or not _is_organizer():
		return
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.close_table(table_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	await _return_home_after_table_closed()


func create_invitation() -> void:
	if busy or table.is_empty() or not _is_organizer() or str(table.get("status", "")) != "open":
		return
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.create_invitation(table_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.rename_table(table_id, table_name)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.create_game(table_id, game_type)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.join_game(table_id, game_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.start_game(table_id, game_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.reveal_game(table_id, game_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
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
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var game_id := str(game.get("game_id", ""))
	var result: ContractResult = await client.submit_choice(table_id, game_id, choice)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly(table_id)
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	_apply_game(result.data)
	notice = ""
	emit_signal("changed")


func _handle_unauthorized(result: ContractResult) -> bool:
	if result.status != 401:
		return false
	_clear_local_session()
	_set_auth(MESSAGE_SESSION_EXPIRED)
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
	_state_epoch += 1
	var epoch := _state_epoch
	_reset_account_state()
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
	var cached_session := SessionStore.load_session(bridge)
	var init_data := auth_channel.init_data().strip_edges()
	var requires_auth := init_data != "" or auth_channel.is_embedded()
	session = {}
	client.set_token("")
	if not requires_auth and not cached_session.is_empty():
		_install_session(cached_session, false)
		epoch = _state_epoch
	var protocol_result: ContractResult = await client.protocol()
	if epoch != _state_epoch:
		return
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
	if requires_auth:
		if init_data == "":
			_clear_local_session()
			_set_auth(MESSAGE_TELEGRAM_CREDENTIAL_MISSING)
			return
		if not await _authenticate(init_data, true):
			return
		epoch = _state_epoch
	if session.is_empty():
		_set_auth("")
		return
	await resolve_route()


func _authenticate(init_data: String, render_failure: bool) -> bool:
	var epoch := _state_epoch
	var result: ContractResult = await auth_channel.authenticate(init_data)
	if epoch != _state_epoch:
		return false
	if result.ok:
		_install_session(result.data)
		return true
	_clear_local_session()
	if render_failure:
		_set_auth(_auth_failure_message(result))
	return false


func _auth_failure_message(result: ContractResult) -> String:
	if result.status == 401:
		return MESSAGE_TELEGRAM_CREDENTIAL_INVALID
	return _error_message(result)


func _install_session(new_session: Dictionary, persist: bool = true) -> void:
	var previous_id := self_participant_id()
	session = new_session
	client.set_token(str(session.get("access_token", "")))
	if persist:
		SessionStore.save_session(bridge, session)
	if previous_id != "" and previous_id != self_participant_id():
		_reset_account_state()
		_state_epoch += 1


## Clears the in-memory bearer, persisted session and account-specific UI state
## without consuming a pending launch invitation.
func _clear_local_session() -> void:
	_state_epoch += 1
	session = {}
	client.set_token("")
	SessionStore.clear_session(bridge)
	_reset_account_state()


func _reset_account_state() -> void:
	_my_tables_request += 1
	my_tables = []
	my_tables_loading = false
	my_tables_error = ""
	table = {}
	game = {}
	invitation_token = ""
	notice = ""
	poll_error = ""
	busy = false
	_polling = false


func _clear_launch_invite() -> void:
	_launch_invite_token = ""
	_launch_invite_public_id = ""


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


func _poll_inner(epoch: int) -> void:
	var table_id := str(table.get("table_id", ""))
	var table_result: ContractResult = await client.get_table(table_id)
	if epoch != _state_epoch:
		return
	if not table_result.ok:
		if _handle_unauthorized(table_result):
			return
		_update_poll_error(_error_message(table_result))
		return
	if screen_kind != "table" or str(table.get("table_id", "")) != table_id:
		return
	if str(table_result.data.get("status", "")) == "closed":
		await _return_home_after_table_closed()
		return
	var game_result: ContractResult = await _fetch_visible_game(table_result.data, game)
	if epoch != _state_epoch:
		return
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
	var epoch := _state_epoch
	var table_result: ContractResult = await client.get_table(table_id)
	if epoch != _state_epoch:
		return false
	if not table_result.ok:
		_handle_unauthorized(table_result)
		return false
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return false
	if str(table_result.data.get("status", "")) == "closed":
		await _return_home_after_table_closed()
		return false
	var game_result: ContractResult = await _fetch_visible_game(table_result.data, game)
	if epoch != _state_epoch:
		return false
	if not game_result.ok:
		_handle_unauthorized(game_result)
		return false
	table = table_result.data
	game = game_result.data
	poll_error = ""
	return true


## Clears table state and returns to My tables after a table closes, either
## locally or through a refresh. The epoch guard drops stale in-flight results.
func _return_home_after_table_closed() -> void:
	_state_epoch += 1
	table = {}
	game = {}
	invitation_token = ""
	busy = false
	notice = ""
	poll_error = ""
	_polling = false
	bridge.replace_path("/")
	await _show_home(MESSAGE_TABLE_CLOSED)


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
