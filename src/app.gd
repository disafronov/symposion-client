class_name SymposionApp
extends RefCounted

# gdlint: disable = max-returns

## Client state and user intentions for the Symposion `/api/v3` wire protocol.
## The app never computes permissions, outcomes or visibility: it renders the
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
var requests: Array = []
var request: Dictionary = {}
var selected_request_id := ""
var bundled_profiles: Array = []
var profiles_loaded := false
var profiles_error := ""
var invitation_token := ""

var screen_kind := "loading"
var screen_title := ""
var screen_message := ""
var notice := ""
var poll_error := ""
var busy := false
var my_tables: Array = []
var my_tables_loading := false
var my_tables_error := ""

var _my_tables_request := 0
var _request_detail_request := 0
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
func _load_table(table_id: String) -> void:
	var epoch := _state_epoch
	table = {}
	request = {}
	requests = []
	selected_request_id = ""
	bundled_profiles = []
	profiles_loaded = false
	profiles_error = ""
	invitation_token = ""
	busy = false
	notice = ""
	poll_error = ""
	_request_detail_request += 1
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
	var detail_token := _request_detail_request
	var requests_state := await _fetch_requests_state(table_id, "", epoch, detail_token)
	if bool(requests_state.get("aborted", false)):
		return
	if not bool(requests_state.get("ok", false)):
		var failure: ContractResult = requests_state.get("failure")
		if _handle_unauthorized(failure):
			return
		_set_fatal("Cannot load table", _error_message(failure))
		return
	_apply_requests_state(requests_state)
	if _is_host() and str(table.get("status", "")) == "open":
		await _load_invitations(table_id, epoch)
		if epoch != _state_epoch:
			return
		_load_host_profiles()
	busy = false
	notice = ""
	poll_error = ""
	_set_screen("table", "", "")


func _load_invitations(table_id: String, epoch: int) -> void:
	var invites_result: ContractResult = await client.list_invitations(table_id)
	if epoch != _state_epoch:
		return
	if not invites_result.ok:
		_handle_unauthorized(invites_result)
		return
	var invites: Array = invites_result.data.get("invitations", [])
	if not invites.is_empty():
		invitation_token = str(invites[invites.size() - 1].get("token", ""))


func _load_host_profiles() -> void:
	bundled_profiles = []
	profiles_error = ""
	if table.is_empty() or not _is_host() or str(table.get("status", "")) != "open":
		profiles_loaded = false
		return
	var loaded := HostProfileToolkit.load_directory()
	profiles_loaded = true
	if not loaded.ok:
		profiles_error = str(loaded.get("message", ""))
		return
	bundled_profiles = loaded.get("profiles", [])


func _fetch_requests_state(
	table_id: String, preferred_request_id: String, epoch: int, detail_token: int
) -> Dictionary:
	if epoch != _state_epoch or detail_token != _request_detail_request:
		return {"aborted": true}
	var list_result: ContractResult = await client.list_requests(table_id)
	if epoch != _state_epoch or detail_token != _request_detail_request:
		return {"aborted": true}
	if not list_result.ok:
		return {"ok": false, "failure": list_result}
	var summaries: Array = list_result.data.get("requests", [])
	var target := preferred_request_id
	if target == "" or not _request_id_in_summaries(summaries, target):
		target = ""
		if not summaries.is_empty():
			target = str(summaries[summaries.size() - 1].get("request_id", ""))
	if target == "":
		return {"ok": true, "requests": summaries, "request": {}, "selected": ""}
	var detail_result: ContractResult = await client.get_request(table_id, target)
	if epoch != _state_epoch or detail_token != _request_detail_request:
		return {"aborted": true}
	if not detail_result.ok:
		return {"ok": false, "failure": detail_result}
	return {
		"ok": true,
		"requests": summaries,
		"request": detail_result.data,
		"selected": target,
	}


func _request_id_in_summaries(summaries: Array, request_id: String) -> bool:
	for summary_value: Variant in summaries:
		if (
			typeof(summary_value) == TYPE_DICTIONARY
			and str(summary_value.get("request_id", "")) == request_id
		):
			return true
	return false


func _apply_requests_state(state: Dictionary) -> void:
	requests = state.get("requests", [])
	request = state.get("request", {})
	selected_request_id = str(state.get("selected", ""))


func select_request(request_id: String) -> void:
	if busy or table.is_empty() or request_id == "":
		return
	var epoch := _state_epoch
	_request_detail_request += 1
	var detail_token := _request_detail_request
	selected_request_id = request_id
	notice = ""
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.get_request(table_id, request_id)
	if (
		epoch != _state_epoch
		or detail_token != _request_detail_request
		or selected_request_id != request_id
		or table.is_empty()
		or str(table.get("table_id", "")) != table_id
	):
		return
	if not result.ok:
		if _handle_unauthorized(result):
			return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if str(result.data.get("request_id", "")) != request_id:
		return
	request = result.data
	notice = ""
	emit_signal("changed")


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
		_set_screen("home", "", _error_message(result))
		return
	var table_id := str(result.data.get("table_id", ""))
	bridge.push_path(ClientRouter.table_path(table_id))
	await _load_table(table_id)


func navigate_home() -> void:
	bridge.push_path("/")
	await resolve_route()


## Leaves the table as a non-host member and navigates home only on success.
func leave_table() -> void:
	if busy or table.is_empty() or _is_host() or str(table.get("status", "")) != "open":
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
			await _refresh_table_quietly()
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if not table.is_empty() and str(table.get("table_id", "")) != table_id:
		return
	_clear_table_state()
	await navigate_home()


## Closes the table as the host and returns to the home table list.
func close_table() -> void:
	if busy or table.is_empty() or not _is_host():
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
			await _refresh_table_quietly()
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	await _return_home_after_table_closed()


func create_invitation() -> void:
	if busy or table.is_empty() or not _is_host() or str(table.get("status", "")) != "open":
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
			await _refresh_table_quietly()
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
	if busy or table.is_empty() or not _is_host() or str(table.get("status", "")) != "open":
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
			await _refresh_table_quietly()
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


## Creates a generic request through the ordinary v3 API.
func compose_request(payload: Dictionary) -> void:
	if busy or table.is_empty() or not _is_host() or str(table.get("status", "")) != "open":
		return
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var result: ContractResult = await client.create_request(table_id, payload)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly()
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	request = result.data
	selected_request_id = str(request.get("request_id", ""))
	_request_detail_request += 1
	var summary := {
		"request_id": selected_request_id,
		"table_id": table_id,
		"title": str(request.get("title", "")),
		"status": str(request.get("status", "")),
		"response_visibility": str(request.get("response_visibility", "")),
		"recipient_ids": request.get("recipients", []).duplicate(),
	}
	requests.append(summary)
	notice = ""
	emit_signal("changed")


## Composes a manual generic request payload and submits it unchanged.
func compose_manual_request(payload: Dictionary) -> void:
	await compose_request(payload)


## Composes and submits a generic request from a loaded bundled profile.
func compose_from_profile(
	profile_id: String, selected_recipient_ids: Array, host_participates: bool
) -> void:
	if busy or table.is_empty() or not _is_host() or str(table.get("status", "")) != "open":
		return
	var profile := _profile_by_id(profile_id)
	if profile.is_empty():
		notice = "This host profile is not available."
		emit_signal("changed")
		return
	var composed := HostProfileToolkit.compose_request(
		profile, table, selected_recipient_ids, host_participates
	)
	if not composed.ok:
		notice = str(composed.get("message", "Unable to compose this profile."))
		emit_signal("changed")
		return
	await compose_request(composed.get("payload", {}))


func _profile_by_id(profile_id: String) -> Dictionary:
	for profile_value: Variant in bundled_profiles:
		if (
			typeof(profile_value) == TYPE_DICTIONARY
			and str(profile_value.get("profile_id", "")) == profile_id
		):
			return profile_value
	return {}


func submit_response(content: Dictionary) -> void:
	if (
		busy
		or table.is_empty()
		or request.is_empty()
		or str(table.get("status", "")) != "open"
		or str(request.get("status", "")) != "open"
		or not bool(request.get("you", {}).get("is_recipient", false))
	):
		return
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var request_id := str(request.get("request_id", ""))
	var result: ContractResult = await client.submit_response(table_id, request_id, content)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly()
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	if selected_request_id == request_id:
		request = result.data
	notice = ""
	emit_signal("changed")


func close_request() -> void:
	await _perform_request_action("close")


func reveal_request() -> void:
	await _perform_request_action("reveal")


func cancel_request() -> void:
	await _perform_request_action("cancel")


func _perform_request_action(action: String) -> void:
	if (
		busy
		or table.is_empty()
		or request.is_empty()
		or not _is_host()
		or str(table.get("status", "")) != "open"
	):
		return
	var epoch := _state_epoch
	busy = true
	notice = ""
	emit_signal("changed")
	var table_id := str(table.get("table_id", ""))
	var request_id := str(request.get("request_id", ""))
	var result: ContractResult
	match action:
		"close":
			result = await client.close_request(table_id, request_id)
		"reveal":
			result = await client.reveal_request(table_id, request_id)
		_:
			result = await client.cancel_request(table_id, request_id)
	if epoch != _state_epoch:
		return
	busy = false
	if not result.ok:
		if _handle_unauthorized(result):
			return
		if result.status == 409:
			await _refresh_table_quietly()
			if epoch != _state_epoch:
				return
		notice = _error_message(result)
		emit_signal("changed")
		return
	if table.is_empty() or str(table.get("table_id", "")) != table_id:
		return
	if selected_request_id == request_id:
		request = result.data
		_update_summary_from_request(result.data)
	notice = ""
	emit_signal("changed")


func _update_summary_from_request(view: Dictionary) -> void:
	var request_id := str(view.get("request_id", ""))
	for index: int in requests.size():
		if (
			typeof(requests[index]) == TYPE_DICTIONARY
			and str(requests[index].get("request_id", "")) == request_id
		):
			requests[index]["title"] = str(view.get("title", ""))
			requests[index]["status"] = str(view.get("status", ""))
			requests[index]["response_visibility"] = str(view.get("response_visibility", ""))
			return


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


func is_host() -> bool:
	if table.is_empty() or session.is_empty():
		return false
	return str(table.get("host_id", "")) == self_participant_id()


func _is_host() -> bool:
	return is_host()


func _boot() -> void:
	_state_epoch += 1
	var epoch := _state_epoch
	_reset_account_state()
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
	_request_detail_request += 1
	my_tables = []
	my_tables_loading = false
	my_tables_error = ""
	_clear_table_state()
	busy = false
	_polling = false


func _clear_table_state() -> void:
	table = {}
	request = {}
	requests = []
	selected_request_id = ""
	bundled_profiles = []
	profiles_loaded = false
	profiles_error = ""
	invitation_token = ""
	notice = ""
	poll_error = ""


func _clear_launch_invite() -> void:
	_launch_invite_token = ""
	_launch_invite_public_id = ""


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
	var detail_token := _request_detail_request
	var requests_state := await _fetch_requests_state(
		table_id, selected_request_id, epoch, detail_token
	)
	if bool(requests_state.get("aborted", false)):
		return
	if not bool(requests_state.get("ok", false)):
		var failure: ContractResult = requests_state.get("failure")
		if _handle_unauthorized(failure):
			return
		_update_poll_error(_error_message(failure))
		return
	if epoch != _state_epoch or screen_kind != "table":
		return
	var new_table: Dictionary = table_result.data
	var new_requests: Array = requests_state.get("requests", [])
	var new_request: Dictionary = requests_state.get("request", {})
	var new_selected := str(requests_state.get("selected", ""))
	var changed_state := (
		new_table != table
		or new_requests != requests
		or new_request != request
		or new_selected != selected_request_id
	)
	var had_error := poll_error != ""
	table = new_table
	requests = new_requests
	request = new_request
	selected_request_id = new_selected
	poll_error = ""
	if changed_state or had_error:
		emit_signal("changed")


func _update_poll_error(message: String) -> void:
	if screen_kind == "table" and poll_error != message:
		poll_error = message
		emit_signal("changed")


func _refresh_table_quietly() -> bool:
	var epoch := _state_epoch
	var table_id := str(table.get("table_id", ""))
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
	var detail_token := _request_detail_request
	var requests_state := await _fetch_requests_state(
		table_id, selected_request_id, epoch, detail_token
	)
	if bool(requests_state.get("aborted", false)):
		return false
	if not bool(requests_state.get("ok", false)):
		var failure: ContractResult = requests_state.get("failure")
		_handle_unauthorized(failure)
		return false
	table = table_result.data
	_apply_requests_state(requests_state)
	poll_error = ""
	return true


## Clears table state and returns to the home table list after a table closes,
## either locally or through a refresh. The epoch guard drops stale results.
func _return_home_after_table_closed() -> void:
	_state_epoch += 1
	_request_detail_request += 1
	_clear_table_state()
	busy = false
	_polling = false
	bridge.replace_path("/")
	await _show_home(MESSAGE_TABLE_CLOSED)


func _set_screen(kind: String, title: String, message: String) -> void:
	screen_kind = kind
	screen_title = title
	screen_message = message
	emit_signal("changed")


func _set_fatal(title: String, message: String) -> void:
	_set_screen("fatal", title, message)


func _set_auth(message: String) -> void:
	_set_screen("auth", "", message)
