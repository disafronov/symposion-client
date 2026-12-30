extends RefCounted

# gdlint: disable = max-returns

## In-memory `/api/v3` contract server for client tests. It mirrors the published
## protocol: host/member table roles, generic requests with explicit recipients
## and typed fields, response visibility filtering, distinct close/reveal/cancel
## lifecycle, idempotent retry, locked responses and no result calculation.

const USERS := {
	"pt-alice": {"display_name": "Alice", "username": "alice_w", "init_data": "init-alice"},
	"pt-bob": {"display_name": "Bob", "username": "bob_tg", "init_data": "init-bob"},
	"pt-carol": {"display_name": "Carol", "username": null, "init_data": "init-carol"},
	"pt-dave": {"display_name": "Dave", "init_data": "init-dave"},
}
const PUBLIC_IDS: Array[String] = ["A7F2", "B8C3", "C9D4"]

var wire_version := 3
var contract_version := "3.0.0"
var field_types: Array = ["single_choice", "free_text"]
var response_visibilities: Array = ["hidden_until_reveal", "host_visible"]
var users: Dictionary = USERS.duplicate(true)
var requests: Array = []
var tables: Dictionary = {}
var tokens: Dictionary = {}
var forced_failure: ContractResult = null
var forced_failure_suffix := ""
var before_response: Callable
var _table_counter := 0
var _request_counter := 0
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
	if path.ends_with("/auth/telegram") and method == "POST":
		return _auth_telegram(body)
	if path == "/api/v3/protocol" and method == "GET":
		return (
			ContractResult
			. success(
				200,
				{
					"wire_version": wire_version,
					"contract_version": contract_version,
					"field_types": field_types.duplicate(),
					"response_visibilities": response_visibilities.duplicate(),
				},
			)
		)
	if not path.begins_with("/api/v3/"):
		return _failure(404, "not_found", "No matching resource was found.")
	var user_id := _user_from_token(token)
	if user_id == "":
		return _failure(401, "unauthenticated", "A valid bearer token is required.")

	var route := _segments(path).slice(2)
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
		if str(table.host_id) != user_id:
			return _failure(403, "not_host", "Only the table host may perform this operation.")
		_close_table(table)
		return ContractResult.success(200, _table_view(table))
	if route.size() == 4 and route[2] == "members" and method == "DELETE":
		return _remove_member(table, user_id, str(route[3]))
	if route.size() == 3 and route[2] == "invitations":
		if not _is_member(table, user_id):
			return _failure(403, "not_a_member", "Requester is not a member of this table.")
		if str(table.host_id) != user_id:
			return _failure(403, "not_host", "Only the table host may perform this operation.")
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
		if str(table.host_id) != user_id:
			return _failure(403, "not_host", "Only the table host may perform this operation.")
		var rename_payload := _body_dict(body)
		var name_value: Variant = rename_payload.get("name")
		if not ContractValidate.is_valid_table_name(name_value):
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		if table.status == "closed":
			return _failure(409, "conflict", "The table is closed.", "table_closed")
		table.name = String(name_value)
		return ContractResult.success(200, _table_view(table))
	if route.size() == 3 and route[2] == "requests":
		if method == "GET":
			return _list_requests(table, user_id)
		if method == "POST":
			if str(table.host_id) != user_id:
				return _failure(403, "not_host", "Only the table host may perform this operation.")
			if table.status == "closed":
				return _failure(409, "conflict", "The table is closed.", "table_closed")
			return _create_request(table, user_id, _body_dict(body))
	if route.size() >= 4 and route[2] == "requests":
		var request_id := str(route[3])
		var request_record := _find_request(table, request_id)
		if request_record.is_empty():
			return _failure(404, "not_found", "No matching resource was found.")
		if route.size() == 4 and method == "GET":
			if not _is_reader(table, request_record, user_id):
				return _no_reader_failure(table, user_id)
			return ContractResult.success(200, _request_view(table, request_record, user_id))
		if route.size() == 5 and route[4] == "responses" and method == "POST":
			return _submit_response(table, request_record, user_id, _body_dict(body))
		if route.size() == 5 and route[4] == "close" and method == "POST":
			return _close_request(table, request_record, user_id)
		if route.size() == 5 and route[4] == "reveal" and method == "POST":
			return _reveal_request(table, request_record, user_id)
		if route.size() == 5 and route[4] == "cancel" and method == "POST":
			return _cancel_request(table, request_record, user_id)
	return _failure(404, "not_found", "No matching resource was found.")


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
	if table.is_empty() or str(table.host_id) != actor_id:
		return ""
	var invitation := _create_invitation(table)
	return str(invitation.get("token", ""))


func request_count() -> int:
	return _request_counter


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
		"host_id": user_id,
		"member_ids": [user_id],
		"invitations": [],
		"request_list": [],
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
	for request_record: Dictionary in table.request_list:
		if request_record.status == "open" or request_record.status == "closed":
			request_record.status = "cancelled"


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
	return ContractResult.success(204, {})


func _member_removal_error(
	table: Dictionary, requester_id: String, target_id: String
) -> Dictionary:
	var is_host: bool = str(table.host_id) == requester_id
	if not _is_member(table, requester_id):
		return {
			"status": 403,
			"code": "not_a_member",
			"message": "Requester is not a member of this table.",
		}
	if requester_id != target_id and not is_host:
		return {
			"status": 403,
			"code": "not_host",
			"message": "Only the table host may perform this operation.",
		}
	if requester_id == target_id and is_host:
		return {
			"status": 409,
			"code": "conflict",
			"message": "The host must close the table instead of leaving.",
			"reason": "host_must_close",
		}
	if table.status == "closed":
		return {
			"status": 409,
			"code": "conflict",
			"message": "The table is closed.",
			"reason": "table_closed",
		}
	if not table.member_ids.has(target_id):
		return {"status": 404, "code": "not_found", "message": "No matching resource was found."}
	return {}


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


func _list_requests(table: Dictionary, viewer_id: String) -> ContractResult:
	var summaries: Array = []
	for request_record: Dictionary in table.request_list:
		if viewer_id == str(table.host_id) or request_record.recipients.has(viewer_id):
			(
				summaries
				. append(
					{
						"request_id": request_record.request_id,
						"table_id": table.table_id,
						"title": request_record.title,
						"status": request_record.status,
						"response_visibility": request_record.response_visibility,
						"recipient_ids": request_record.recipients.duplicate(),
					}
				)
			)
	return ContractResult.success(200, {"requests": summaries})


func _create_request(table: Dictionary, host_id: String, payload: Dictionary) -> ContractResult:
	var title_value: Variant = payload.get("title")
	var content_value: Variant = payload.get("content")
	var visibility_value: Variant = payload.get("response_visibility")
	if (
		not ContractValidate.is_valid_request_title(title_value)
		or not ContractValidate.is_valid_request_content(content_value)
		or typeof(visibility_value) != TYPE_STRING
		or not response_visibilities.has(visibility_value)
	):
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	var fields_value: Variant = payload.get("fields")
	if typeof(fields_value) != TYPE_ARRAY or fields_value.is_empty():
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	var fields: Array = []
	var seen_keys := {}
	for field_value: Variant in fields_value:
		var checked := ContractValidate.expect_request_field(field_value)
		if not checked.ok:
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		var normalized: Dictionary = checked.value
		if not field_types.has(str(normalized.get("type", ""))):
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		var key := str(normalized.get("key", ""))
		if seen_keys.has(key):
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		seen_keys[key] = true
		fields.append(normalized)
	var recipients_value: Variant = payload.get("recipients")
	if typeof(recipients_value) != TYPE_ARRAY or recipients_value.is_empty():
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	var chosen := {}
	for recipient_value: Variant in recipients_value:
		var participant_id := str(recipient_value)
		if (
			typeof(recipient_value) != TYPE_STRING
			or participant_id == ""
			or chosen.has(participant_id)
			or not table.member_ids.has(participant_id)
		):
			return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
		chosen[participant_id] = true
	var recipients: Array = []
	for member_id: String in table.member_ids:
		if chosen.has(member_id):
			recipients.append(member_id)
	_request_counter += 1
	var request_record := {
		"request_id": "req-%d" % _request_counter,
		"table_id": table.table_id,
		"title": String(title_value),
		"content": String(content_value),
		"fields": fields,
		"recipients": recipients,
		"response_visibility": String(visibility_value),
		"status": "open",
		"responses": {},
	}
	table.request_list.append(request_record)
	return ContractResult.success(201, _request_view(table, request_record, host_id))


func _find_request(table: Dictionary, request_id: String) -> Dictionary:
	for request_record: Dictionary in table.request_list:
		if str(request_record.request_id) == request_id:
			return request_record
	return {}


func _is_reader(table: Dictionary, request_record: Dictionary, user_id: String) -> bool:
	if not _is_member(table, user_id):
		return false
	return str(table.host_id) == user_id or request_record.recipients.has(user_id)


func _no_reader_failure(table: Dictionary, user_id: String) -> ContractResult:
	if not _is_member(table, user_id):
		return _failure(403, "not_a_member", "Requester is not a member of this table.")
	return _failure(
		403, "not_a_recipient", "Requester is not an authorized recipient of this request."
	)


func _submit_response(
	table: Dictionary, request_record: Dictionary, user_id: String, payload: Dictionary
) -> ContractResult:
	if not _is_member(table, user_id):
		return _failure(403, "not_a_member", "Requester is not a member of this table.")
	if not request_record.recipients.has(user_id):
		return _failure(
			403, "not_a_recipient", "Requester is not an authorized recipient of this request."
		)
	if table.status == "closed":
		return _failure(409, "conflict", "The table is closed.", "table_closed")
	if str(request_record.status) != "open":
		return _failure(
			409,
			"conflict",
			"The request is no longer accepting responses.",
			"request_state_invalid"
		)
	var content: Variant = payload.get("content")
	if typeof(content) != TYPE_DICTIONARY:
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	var valid := _valid_response_content(request_record, content)
	if not valid:
		return _failure(400, "invalid_request", "The request body does not satisfy the schema.")
	var responses: Dictionary = request_record.responses
	if responses.has(user_id):
		if responses[user_id] == content:
			return ContractResult.success(200, _request_view(table, request_record, user_id))
		return _failure(
			409, "conflict", "A different response is already locked in.", "response_locked"
		)
	responses[user_id] = content.duplicate(true)
	return ContractResult.success(200, _request_view(table, request_record, user_id))


func _valid_response_content(request_record: Dictionary, content: Dictionary) -> bool:
	var fields: Array = request_record.fields
	if content.size() != fields.size():
		return false
	for field_value: Variant in fields:
		var field: Dictionary = field_value
		var key := str(field.get("key", ""))
		if not content.has(key):
			return false
		var value: Variant = content.get(key)
		match str(field.get("type", "")):
			"single_choice":
				if typeof(value) != TYPE_STRING:
					return false
				var found := false
				for option_value: Variant in field.get("options", []):
					if (
						typeof(option_value) == TYPE_DICTIONARY
						and str(option_value.get("value", "")) == String(value)
					):
						found = true
						break
				if not found:
					return false
			"free_text":
				if typeof(value) != TYPE_STRING:
					return false
				var text := String(value)
				if text.length() < 1 or text.length() > int(field.get("max_length", 0)):
					return false
			_:
				return false
	return true


func _close_request(
	table: Dictionary, request_record: Dictionary, user_id: String
) -> ContractResult:
	var authority := _request_host_action_failure(table, user_id)
	if authority != null:
		return authority
	if str(request_record.status) == "revealed" or str(request_record.status) == "cancelled":
		return _failure(
			409,
			"conflict",
			"The request state does not allow this operation.",
			"request_state_invalid"
		)
	request_record.status = "closed"
	return ContractResult.success(200, _request_view(table, request_record, user_id))


func _reveal_request(
	table: Dictionary, request_record: Dictionary, user_id: String
) -> ContractResult:
	var authority := _request_host_action_failure(table, user_id)
	if authority != null:
		return authority
	if str(request_record.status) == "cancelled":
		return _failure(
			409,
			"conflict",
			"The request state does not allow this operation.",
			"request_state_invalid"
		)
	request_record.status = "revealed"
	return ContractResult.success(200, _request_view(table, request_record, user_id))


func _cancel_request(
	table: Dictionary, request_record: Dictionary, user_id: String
) -> ContractResult:
	var authority := _request_host_action_failure(table, user_id)
	if authority != null:
		return authority
	if str(request_record.status) == "revealed":
		return _failure(
			409,
			"conflict",
			"The request state does not allow this operation.",
			"request_state_invalid"
		)
	request_record.status = "cancelled"
	return ContractResult.success(200, _request_view(table, request_record, user_id))


func _request_host_action_failure(table: Dictionary, user_id: String) -> ContractResult:
	if not _is_member(table, user_id):
		return _failure(403, "not_a_member", "Requester is not a member of this table.")
	if str(table.host_id) != user_id:
		return _failure(403, "not_host", "Only the table host may perform this operation.")
	if table.status == "closed":
		return _failure(409, "conflict", "The table is closed.", "table_closed")
	return null


func _request_view(table: Dictionary, request_record: Dictionary, viewer_id: String) -> Dictionary:
	var responses: Array = []
	var is_host: bool = str(table.host_id) == viewer_id
	var status := str(request_record.status)
	var visibility := str(request_record.response_visibility)
	for recipient_id: String in request_record.recipients:
		var responded: bool = request_record.responses.has(recipient_id)
		var content: Variant = null
		if responded:
			if status == "revealed":
				content = request_record.responses[recipient_id].duplicate(true)
			elif visibility == "host_visible" and is_host:
				content = request_record.responses[recipient_id].duplicate(true)
			elif recipient_id == viewer_id:
				content = request_record.responses[recipient_id].duplicate(true)
		(
			responses
			. append(
				{
					"participant_id": recipient_id,
					"responded": responded,
					"content": content,
				}
			)
		)
	var is_recipient: bool = request_record.recipients.has(viewer_id)
	var responded_self: bool = is_recipient and request_record.responses.has(viewer_id)
	return {
		"request_id": request_record.request_id,
		"table_id": table.table_id,
		"title": request_record.title,
		"content": request_record.content,
		"fields": request_record.fields.duplicate(true),
		"recipients": request_record.recipients.duplicate(),
		"response_visibility": visibility,
		"status": status,
		"you":
		{
			"participant_id": viewer_id,
			"is_recipient": is_recipient,
			"responded": responded_self,
		},
		"responses": responses,
	}


func _table_view(table: Dictionary) -> Dictionary:
	var members: Array = []
	for participant_id: String in table.member_ids:
		var member := {
			"participant_id": participant_id,
			"role": "host" if participant_id == table.host_id else "member",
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
		"host_id": table.host_id,
		"members": members,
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
