class_name ContractValidate
extends RefCounted

## Runtime validation of `/api/v3` responses. Unknown fields are ignored so future
## compatible contract releases can add fields safely.

const TABLE_STATUSES: Array[String] = ["open", "closed"]
const MEMBER_ROLES: Array[String] = ["host", "member"]
const REQUEST_STATUSES: Array[String] = ["open", "closed", "revealed", "cancelled"]
const RESPONSE_VISIBILITIES: Array[String] = ["hidden_until_reveal", "host_visible"]
const IDENTIFIER_PATTERN := "^[a-z][a-z0-9_]*$"
const TABLE_NAME_MAX_LENGTH := 64
const REQUEST_TITLE_MAX_LENGTH := 200
const REQUEST_CONTENT_MAX_LENGTH := 4000
const FIELD_LABEL_MAX_LENGTH := 200
const FIELD_KEY_MAX_LENGTH := 64
const CHOICE_VALUE_MAX_LENGTH := 64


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


static func _matches_pattern(value: String, pattern: String) -> bool:
	var regex := RegEx.new()
	regex.compile(pattern)
	return regex.search(value) != null


static func _is_valid_trimmed_text(value: Variant, max_length: int) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var text := String(value)
	if text.length() < 1 or text.length() > max_length:
		return false
	if text.strip_edges() != text:
		return false
	for index: int in text.length():
		var code := text.unicode_at(index)
		if code <= 0x1F or code == 0x7F:
			return false
	return true


static func is_valid_table_name(value: Variant) -> bool:
	return _is_valid_trimmed_text(value, TABLE_NAME_MAX_LENGTH)


static func is_valid_request_title(value: Variant) -> bool:
	return _is_valid_trimmed_text(value, REQUEST_TITLE_MAX_LENGTH)


static func is_valid_field_label(value: Variant) -> bool:
	return _is_valid_trimmed_text(value, FIELD_LABEL_MAX_LENGTH)


static func is_valid_request_content(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var text := String(value)
	return text.length() >= 1 and text.length() <= REQUEST_CONTENT_MAX_LENGTH


static func is_valid_field_type(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_STRING
		and String(value) != ""
		and _matches_pattern(String(value), IDENTIFIER_PATTERN)
	)


static func is_valid_field_key(value: Variant) -> bool:
	return is_valid_field_type(value) and String(value).length() <= FIELD_KEY_MAX_LENGTH


static func is_valid_choice_value(value: Variant) -> bool:
	return is_valid_field_type(value) and String(value).length() <= CHOICE_VALUE_MAX_LENGTH


static func is_valid_response_visibility(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_STRING
		and String(value) != ""
		and _matches_pattern(String(value), IDENTIFIER_PATTERN)
	)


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
	var field_types_value: Variant = record.get("field_types")
	if typeof(field_types_value) != TYPE_ARRAY or field_types_value.is_empty():
		return _invalid("protocol")
	var field_types: Array = []
	for field_type: Variant in field_types_value:
		if not is_valid_field_type(field_type):
			return _invalid("protocol")
		field_types.append(String(field_type))
	var visibilities_value: Variant = record.get("response_visibilities")
	if typeof(visibilities_value) != TYPE_ARRAY or visibilities_value.is_empty():
		return _invalid("protocol")
	var visibilities: Array = []
	for visibility: Variant in visibilities_value:
		if not is_valid_response_visibility(visibility):
			return _invalid("protocol")
		visibilities.append(String(visibility))
	return _ok(
		{
			"wire_version": wire_version,
			"contract_version": String(contract_version),
			"field_types": field_types,
			"response_visibilities": visibilities,
		}
	)


static func expect_table_view(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("table")
	var record: Dictionary = value
	var table_id := _id_field(record, "table_id")
	var name_value: Variant = record.get("name")
	var public_id := _id_field(record, "public_id")
	var host_id := _id_field(record, "host_id")
	var status: Variant = record.get("status")
	if (
		table_id == ""
		or not is_valid_table_name(name_value)
		or public_id == ""
		or host_id == ""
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
	return _ok(
		{
			"table_id": table_id,
			"name": String(name_value),
			"public_id": public_id,
			"status": String(status),
			"host_id": host_id,
			"members": members,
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


## Validates one generic typed input field. Known v3 field types are fully
## validated; unknown future field types are preserved with their discriminator,
## key and label so callers can handle them without misinterpreting known fields.
static func expect_request_field(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("request field")
	var record: Dictionary = value
	var field_type: Variant = record.get("type")
	var field_key: Variant = record.get("key")
	var label: Variant = record.get("label")
	if (
		not is_valid_field_type(field_type)
		or not is_valid_field_key(field_key)
		or not is_valid_field_label(label)
	):
		return _invalid("request field")
	var normalized := {
		"type": String(field_type),
		"key": String(field_key),
		"label": String(label),
	}
	match String(field_type):
		"single_choice":
			var options_value: Variant = record.get("options")
			if typeof(options_value) != TYPE_ARRAY or options_value.size() < 2:
				return _invalid("request field")
			var options: Array = []
			var seen_values := {}
			for option_value: Variant in options_value:
				if not _is_record(option_value):
					return _invalid("request field")
				var option_record: Dictionary = option_value
				var option_value_field: Variant = option_record.get("value")
				var option_label: Variant = option_record.get("label")
				if (
					not is_valid_choice_value(option_value_field)
					or not is_valid_field_label(option_label)
					or seen_values.has(String(option_value_field))
				):
					return _invalid("request field")
				seen_values[String(option_value_field)] = true
				(
					options
					. append(
						{
							"value": String(option_value_field),
							"label": String(option_label),
						}
					)
				)
			normalized["options"] = options
		"free_text":
			var max_length_value: Variant = record.get("max_length")
			if typeof(max_length_value) != TYPE_INT and typeof(max_length_value) != TYPE_FLOAT:
				return _invalid("request field")
			if (
				typeof(max_length_value) == TYPE_FLOAT
				and not is_equal_approx(float(max_length_value), floor(float(max_length_value)))
			):
				return _invalid("request field")
			var max_length := int(max_length_value)
			if max_length < 1:
				return _invalid("request field")
			normalized["max_length"] = max_length
		_:
			pass
	return _ok(normalized)


static func _expect_request_fields(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.is_empty():
		return _invalid("request")
	var fields: Array = []
	var seen_keys := {}
	for field_value: Variant in value:
		var checked := expect_request_field(field_value)
		if not checked.ok:
			return _invalid("request")
		var key := str(checked.value.get("key", ""))
		if seen_keys.has(key):
			return _invalid("request")
		seen_keys[key] = true
		fields.append(checked.value)
	return _ok({"fields": fields})


static func _expect_response_content(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("request")
	return _ok({"content": value})


static func expect_request_view(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("request")
	var record: Dictionary = value
	var request_id := _id_field(record, "request_id")
	var table_id := _id_field(record, "table_id")
	var title_value: Variant = record.get("title")
	var content_value: Variant = record.get("content")
	var visibility: Variant = record.get("response_visibility")
	var status: Variant = record.get("status")
	if (
		request_id == ""
		or table_id == ""
		or not is_valid_request_title(title_value)
		or not is_valid_request_content(content_value)
		or not is_valid_response_visibility(visibility)
		or typeof(status) != TYPE_STRING
		or not REQUEST_STATUSES.has(status)
	):
		return _invalid("request")
	var fields_checked := _expect_request_fields(record.get("fields"))
	if not fields_checked.ok:
		return _invalid("request")
	if typeof(record.get("recipients")) != TYPE_ARRAY or record.get("recipients").is_empty():
		return _invalid("request")
	var recipients: Array = []
	var seen_recipients := {}
	for recipient_value: Variant in record.get("recipients"):
		if not _is_id(recipient_value) or seen_recipients.has(String(recipient_value)):
			return _invalid("request")
		seen_recipients[String(recipient_value)] = true
		recipients.append(String(recipient_value))
	var you_value: Variant = record.get("you")
	if not _is_record(you_value):
		return _invalid("request")
	var you_record: Dictionary = you_value
	var you_id := _id_field(you_record, "participant_id")
	if (
		you_id == ""
		or typeof(you_record.get("is_recipient")) != TYPE_BOOL
		or typeof(you_record.get("responded")) != TYPE_BOOL
	):
		return _invalid("request")
	if typeof(record.get("responses")) != TYPE_ARRAY:
		return _invalid("request")
	var responses_value: Array = record.get("responses")
	if responses_value.size() != recipients.size():
		return _invalid("request")
	var responses: Array = []
	for index: int in responses_value.size():
		var response_value: Variant = responses_value[index]
		if not _is_record(response_value):
			return _invalid("request")
		var response_record: Dictionary = response_value
		var participant_id := _id_field(response_record, "participant_id")
		if participant_id == "" or participant_id != str(recipients[index]):
			return _invalid("request")
		if typeof(response_record.get("responded")) != TYPE_BOOL:
			return _invalid("request")
		if not response_record.has("content"):
			return _invalid("request")
		var content: Variant = response_record.get("content")
		var normalized_content: Variant = null
		if content != null:
			var content_checked := _expect_response_content(content)
			if not content_checked.ok:
				return _invalid("request")
			normalized_content = content_checked.value.get("content")
		(
			responses
			. append(
				{
					"participant_id": participant_id,
					"responded": bool(response_record.get("responded")),
					"content": normalized_content,
				}
			)
		)
	return _ok(
		{
			"request_id": request_id,
			"table_id": table_id,
			"title": String(title_value),
			"content": String(content_value),
			"fields": fields_checked.value.get("fields", []),
			"recipients": recipients,
			"response_visibility": String(visibility),
			"status": String(status),
			"you":
			{
				"participant_id": you_id,
				"is_recipient": bool(you_record.get("is_recipient")),
				"responded": bool(you_record.get("responded")),
			},
			"responses": responses,
		}
	)


static func expect_request_summary(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("request list")
	var record: Dictionary = value
	var request_id := _id_field(record, "request_id")
	var table_id := _id_field(record, "table_id")
	var title_value: Variant = record.get("title")
	var visibility: Variant = record.get("response_visibility")
	var status: Variant = record.get("status")
	if (
		request_id == ""
		or table_id == ""
		or not is_valid_request_title(title_value)
		or not is_valid_response_visibility(visibility)
		or typeof(status) != TYPE_STRING
		or not REQUEST_STATUSES.has(status)
	):
		return _invalid("request list")
	if typeof(record.get("recipient_ids")) != TYPE_ARRAY or record.get("recipient_ids").is_empty():
		return _invalid("request list")
	var recipient_ids: Array = []
	for recipient_id: Variant in record.get("recipient_ids"):
		if not _is_id(recipient_id):
			return _invalid("request list")
		recipient_ids.append(String(recipient_id))
	return _ok(
		{
			"request_id": request_id,
			"table_id": table_id,
			"title": String(title_value),
			"status": String(status),
			"response_visibility": String(visibility),
			"recipient_ids": recipient_ids,
		}
	)


static func expect_request_list(value: Variant) -> Dictionary:
	if not _is_record(value):
		return _invalid("request list")
	var record: Dictionary = value
	if typeof(record.get("requests")) != TYPE_ARRAY:
		return _invalid("request list")
	var requests: Array = []
	for item: Variant in record.get("requests"):
		var checked := expect_request_summary(item)
		if not checked.ok:
			return _invalid("request list")
		requests.append(checked.value)
	return _ok({"requests": requests})
