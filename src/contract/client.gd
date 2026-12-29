class_name ContractClient
extends RefCounted

## Thin bearer-authenticated client for the Symposion `/v1` wire protocol.
## It never interprets Telegram data and never calculates game outcomes.

var _transport: Object
var _server_url := ""
var _token := ""


func _init(transport: Object, server_url: String) -> void:
	_transport = transport
	_server_url = server_url


func set_token(token: String) -> void:
	_token = token


func protocol() -> ContractResult:
	var raw: ContractResult = await _request("GET", "/protocol", null, "")
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_protocol_info(raw.data))


func create_table() -> ContractResult:
	var raw: ContractResult = await _request_authed("POST", "/tables")
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_view(raw.data))


## Lists the authenticated user's open tables ordered by creation, oldest first.
func list_tables() -> ContractResult:
	var raw: ContractResult = await _request_authed("GET", "/tables")
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_list(raw.data))


func get_table(table_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed("GET", "/tables/%s" % table_id.uri_encode())
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_view(raw.data))


func rename_table(table_id: String, table_name: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST", "/tables/%s/rename" % table_id.uri_encode(), {"name": table_name}
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_view(raw.data))


## Removes a table member; a non-organizer removes only itself to leave.
func remove_member(table_id: String, participant_id: String) -> ContractResult:
	return await _request_authed(
		"DELETE",
		"/tables/%s/members/%s" % [table_id.uri_encode(), participant_id.uri_encode()],
	)


## Closes a table as the organizer and returns the closed table view.
func close_table(table_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST", "/tables/%s/close" % table_id.uri_encode()
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_view(raw.data))


func list_invitations(table_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"GET", "/tables/%s/invitations" % table_id.uri_encode()
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_invitation_list(raw.data))


func create_invitation(table_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST", "/tables/%s/invitations" % table_id.uri_encode()
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_invitation(raw.data))


func accept_invitation(token: String) -> ContractResult:
	var raw: ContractResult = await _request_authed("POST", "/invitations/accept", {"token": token})
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_table_view(raw.data))


func list_games(table_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"GET", "/tables/%s/games" % table_id.uri_encode()
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_list(raw.data))


func get_game(table_id: String, game_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"GET",
		"/tables/%s/games/%s" % [table_id.uri_encode(), game_id.uri_encode()],
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_view(raw.data))


func create_game(table_id: String, game_type: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST",
		"/tables/%s/games" % table_id.uri_encode(),
		{"game_type": game_type},
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_view(raw.data))


func join_game(table_id: String, game_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST",
		"/tables/%s/games/%s/players" % [table_id.uri_encode(), game_id.uri_encode()],
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_view(raw.data))


func start_game(table_id: String, game_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST",
		"/tables/%s/games/%s/start" % [table_id.uri_encode(), game_id.uri_encode()],
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_view(raw.data))


func submit_choice(table_id: String, game_id: String, choice: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST",
		"/tables/%s/games/%s/actions" % [table_id.uri_encode(), game_id.uri_encode()],
		{
			"game_type": ContractProtocol.RPS_GAME_TYPE,
			"action": "choose",
			"choice": choice,
		},
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_game_view(raw.data))


func reveal_game(table_id: String, game_id: String) -> ContractResult:
	var raw: ContractResult = await _request_authed(
		"POST",
		"/tables/%s/games/%s/reveal" % [table_id.uri_encode(), game_id.uri_encode()],
	)
	if not raw.ok:
		return raw
	return _validated(raw, ContractValidate.expect_rps_game_view(raw.data))


func _request_authed(method: String, path: String, body: Variant = null) -> ContractResult:
	return await _request(method, path, body, _token)


func _request(method: String, path: String, body: Variant, token: String) -> ContractResult:
	var url := ContractProtocol.endpoint(_server_url, path)
	var result: ContractResult = await _transport.request_json(method, url, body, token)
	return result


func _validated(raw: ContractResult, checked: Dictionary) -> ContractResult:
	if not checked.ok:
		return ContractResult.failure(raw.status, "invalid_response", checked.message)
	return ContractResult.success(raw.status, checked.value)
