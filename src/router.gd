class_name ClientRouter
extends RefCounted

## Path-based routes and invite-link parsing. Hash fragments stay free for
## Telegram launch data.

const START_PARAM_PREFIX := "join_"
const START_PARAM_V2_PREFIX := "join2_"
const BASE64URL_PATTERN := "^[A-Za-z0-9_-]+$"


static func _decode_segment(segment: String) -> String:
	var index := 0
	while index < segment.length():
		if segment[index] == "%":
			if index + 2 >= segment.length():
				return segment
			var hex := segment.substr(index + 1, 2)
			var regex := RegEx.new()
			regex.compile("^[0-9A-Fa-f]{2}$")
			if regex.search(hex) == null:
				return segment
			index += 3
		else:
			index += 1
	return segment.uri_decode()


static func parse_route(pathname: String) -> Dictionary:
	var segments: Array[String] = []
	for segment: String in pathname.split("/", false):
		segments.append(_decode_segment(segment))
	if segments.is_empty():
		return {"name": "home"}
	if segments.size() == 2 and segments[0] == "join":
		return {"name": "join", "code": segments[1], "public_id": ""}
	if segments.size() == 3 and segments[0] == "join":
		return {"name": "join", "code": segments[2], "public_id": segments[1]}
	if segments.size() == 2 and segments[0] == "tables":
		return {"name": "table", "id": segments[1]}
	return {"name": "not_found"}


static func extract_invite_code(input: String) -> String:
	return str(extract_invite_target(input).get("code", ""))


## Parses a full invite link (with or without the public table identifier) or
## a raw invite code. Returns the authorization token and optional public id.
static func extract_invite_target(input: String) -> Dictionary:
	var trimmed := input.strip_edges()
	if trimmed == "":
		return {}
	var regex := RegEx.new()
	regex.compile("(?:^|/)join/(?:([^/?#]+)/)?([^/?#]+)/?(?:[?#].*)?$")
	var regex_match := regex.search(trimmed)
	if regex_match != null:
		var code := _decode_segment(regex_match.get_string(2))
		if code == "":
			return {}
		var public_id_raw := regex_match.get_string(1)
		return {
			"code": code,
			"public_id": _decode_segment(public_id_raw) if public_id_raw != "" else "",
		}
	if (
		trimmed.contains(" ")
		or trimmed.contains("\t")
		or trimmed.contains("\n")
		or trimmed.contains("\r")
		or trimmed.contains("/")
		or trimmed.contains("?")
		or trimmed.contains("#")
	):
		return {}
	return {"code": trimmed, "public_id": ""}


static func invite_path(token: String, public_id: String = "") -> String:
	if public_id != "":
		return "/join/%s/%s" % [public_id.uri_encode(), token.uri_encode()]
	return "/join/" + token.uri_encode()


static func invite_start_param(token: String, public_id: String = "") -> String:
	if token == "":
		return ""
	if public_id != "":
		var payload := JSON.stringify({"public_id": public_id, "token": token})
		return START_PARAM_V2_PREFIX + _base64url_encode(payload.to_utf8_buffer())
	return START_PARAM_PREFIX + _base64url_encode(token.to_utf8_buffer())


static func parse_start_param(payload: String) -> String:
	return str(parse_start_target(payload).get("token", ""))


## Parses both legacy token-only Telegram start parameters and current
## parameters that also carry the non-secret public table identifier.
static func parse_start_target(payload: String) -> Dictionary:
	if payload.begins_with(START_PARAM_V2_PREFIX):
		var decoded := _decode_base64url_text(payload.substr(START_PARAM_V2_PREFIX.length()))
		if decoded == "":
			return {}
		var parser := JSON.new()
		if parser.parse(decoded) != OK:
			return {}
		var parsed: Variant = parser.data
		if typeof(parsed) != TYPE_DICTIONARY:
			return {}
		var record: Dictionary = parsed
		var token_value: Variant = record.get("token")
		var public_id_value: Variant = record.get("public_id")
		if typeof(token_value) != TYPE_STRING or String(token_value) == "":
			return {}
		if typeof(public_id_value) != TYPE_STRING or String(public_id_value) == "":
			return {}
		return {"token": String(token_value), "public_id": String(public_id_value)}
	if not payload.begins_with(START_PARAM_PREFIX):
		return {}
	var token := _decode_base64url_text(payload.substr(START_PARAM_PREFIX.length()))
	if token == "":
		return {}
	return {"token": token, "public_id": ""}


static func _decode_base64url_text(encoded: String) -> String:
	if encoded == "" or encoded.length() % 4 == 1:
		return ""
	var regex := RegEx.new()
	regex.compile(BASE64URL_PATTERN)
	if regex.search(encoded) == null:
		return ""
	var bytes := _base64url_decode(encoded)
	if bytes.is_empty() or _base64url_encode(bytes) != encoded:
		return ""
	var text := bytes.get_string_from_utf8()
	if text == "" or text.to_utf8_buffer() != bytes:
		return ""
	return text


static func _base64url_encode(bytes: PackedByteArray) -> String:
	var encoded := Marshalls.raw_to_base64(bytes)
	encoded = encoded.replace("+", "-").replace("/", "_")
	while encoded.ends_with("="):
		encoded = encoded.left(-1)
	return encoded


static func _base64url_decode(encoded: String) -> PackedByteArray:
	var padded := encoded.replace("-", "+").replace("_", "/")
	while padded.length() % 4 != 0:
		padded += "="
	return Marshalls.base64_to_raw(padded)


static func table_path(table_id: String) -> String:
	return "/tables/" + table_id.uri_encode()
