class_name ClientRouter
extends RefCounted

## Path-based routes and invite-link parsing. Hash fragments stay free for
## Telegram launch data.

const START_PARAM_PREFIX := "join_"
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
		return {"name": "join", "code": segments[1]}
	if segments.size() == 2 and segments[0] == "tables":
		return {"name": "table", "id": segments[1]}
	return {"name": "not_found"}


static func extract_invite_code(input: String) -> String:
	var trimmed := input.strip_edges()
	if trimmed == "":
		return ""
	var regex := RegEx.new()
	regex.compile("(?:^|/)join/([^/?#]+)/?(?:[?#].*)?$")
	var regex_match := regex.search(trimmed)
	if regex_match != null:
		return _decode_segment(regex_match.get_string(1))
	if (
		trimmed.contains(" ")
		or trimmed.contains("\t")
		or trimmed.contains("\n")
		or trimmed.contains("\r")
		or trimmed.contains("/")
		or trimmed.contains("?")
		or trimmed.contains("#")
	):
		return ""
	return trimmed


static func invite_path(token: String) -> String:
	return "/join/" + token.uri_encode()


static func invite_start_param(token: String) -> String:
	if token == "":
		return ""
	return START_PARAM_PREFIX + _base64url_encode(token.to_utf8_buffer())


static func parse_start_param(payload: String) -> String:
	if not payload.begins_with(START_PARAM_PREFIX):
		return ""
	var encoded := payload.substr(START_PARAM_PREFIX.length())
	if encoded == "" or encoded.length() % 4 == 1:
		return ""
	var regex := RegEx.new()
	regex.compile(BASE64URL_PATTERN)
	if regex.search(encoded) == null:
		return ""
	var bytes := _base64url_decode(encoded)
	if bytes.is_empty() or _base64url_encode(bytes) != encoded:
		return ""
	var token := bytes.get_string_from_utf8()
	if token == "" or token.to_utf8_buffer() != bytes:
		return ""
	return token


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
