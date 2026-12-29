class_name ClientConfig
extends RefCounted

## Runtime configuration injected as /config.js by the container entrypoint.

const DEFAULT_WIRE_VERSION := 1
const DEFAULT_TELEGRAM_AUTH_PATH := "/api/v1/auth/telegram"
const UNSUPPORTED_CHARS: Array[String] = [" ", "\t", "\n", "\r", '"', "'", "<", ">", "\\"]

var server_url := ""
var public_url := ""
var wire_version := DEFAULT_WIRE_VERSION
var telegram_auth_path := DEFAULT_TELEGRAM_AUTH_PATH
var telegram_app_url := ""


static func default_config() -> ClientConfig:
	return ClientConfig.new()


static func from_bridge(bridge: BrowserBridge) -> Dictionary:
	return parse_json(bridge.config_json())


static func parse_json(raw: String) -> Dictionary:
	var parsed: Variant = {}
	if raw.strip_edges() != "":
		var parser := JSON.new()
		if parser.parse(raw) != OK:
			return _failure("The client configuration is invalid.")
		parsed = parser.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return _failure("The client configuration is invalid.")

	var server_check := _normalize_base(parsed.get("serverUrl"), "serverUrl")
	if not server_check.ok:
		return _failure(server_check.message)
	var public_check := _normalize_base(parsed.get("publicUrl"), "publicUrl")
	if not public_check.ok:
		return _failure(public_check.message)
	var wire_check := _parse_wire_version(parsed.get("wireVersion"))
	if not wire_check.ok:
		return _failure(wire_check.message)
	var auth_check := _parse_auth_path(parsed.get("telegramAuthPath"))
	if not auth_check.ok:
		return _failure(auth_check.message)
	var app_url_check := _parse_telegram_app_url(parsed.get("telegramAppUrl"))
	if not app_url_check.ok:
		return _failure(app_url_check.message)

	var config := ClientConfig.new()
	config.server_url = server_check.value
	config.public_url = public_check.value
	config.wire_version = wire_check.value
	config.telegram_auth_path = auth_check.value
	config.telegram_app_url = app_url_check.value
	return {"ok": true, "config": config, "message": ""}


static func build_invite_url(
	public_url: String, origin: String, token: String, telegram_app_url: String = ""
) -> String:
	if telegram_app_url != "":
		var app_base := telegram_app_url
		while app_base.ends_with("/"):
			app_base = app_base.left(-1)
		return app_base + "?startapp=" + ClientRouter.invite_start_param(token).uri_encode()
	var base := public_url if public_url != "" else origin
	while base.ends_with("/"):
		base = base.left(-1)
	return base + "/join/" + token.uri_encode()


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "config": null, "message": message}


static func _has_unsupported_characters(value: String) -> bool:
	for character: String in UNSUPPORTED_CHARS:
		if value.contains(character):
			return true
	return false


static func _normalize_base(value: Variant, field_name: String) -> Dictionary:
	if value == null:
		return {"ok": true, "value": "", "message": ""}
	if typeof(value) != TYPE_STRING:
		return {"ok": false, "value": "", "message": "%s must be a string." % field_name}
	var trimmed := String(value).strip_edges()
	while trimmed.ends_with("/"):
		trimmed = trimmed.left(-1)
	if _has_unsupported_characters(trimmed):
		return {
			"ok": false,
			"value": "",
			"message": "%s contains unsupported characters." % field_name,
		}
	return {"ok": true, "value": trimmed, "message": ""}


static func _parse_wire_version(value: Variant) -> Dictionary:
	if value == null:
		return {"ok": true, "value": DEFAULT_WIRE_VERSION, "message": ""}
	var parsed := 0
	match typeof(value):
		TYPE_INT:
			parsed = int(value)
		TYPE_FLOAT:
			if not is_equal_approx(float(value), floor(float(value))):
				return {
					"ok": false, "value": 0, "message": "wireVersion must be a positive integer."
				}
			parsed = int(value)
		TYPE_STRING:
			var text := String(value).strip_edges()
			var regex := RegEx.new()
			regex.compile("^[0-9]+$")
			if regex.search(text) == null:
				return {
					"ok": false, "value": 0, "message": "wireVersion must be a positive integer."
				}
			parsed = int(text)
		_:
			return {"ok": false, "value": 0, "message": "wireVersion must be a positive integer."}
	if parsed < 1:
		return {"ok": false, "value": 0, "message": "wireVersion must be a positive integer."}
	return {"ok": true, "value": parsed, "message": ""}


static func _parse_telegram_app_url(value: Variant) -> Dictionary:
	if value == null:
		return {"ok": true, "value": "", "message": ""}
	if typeof(value) != TYPE_STRING:
		return {"ok": false, "value": "", "message": "telegramAppUrl must be a string."}
	var trimmed := String(value).strip_edges()
	if trimmed == "":
		return {"ok": true, "value": "", "message": ""}
	while trimmed.ends_with("/"):
		trimmed = trimmed.left(-1)
	if _has_unsupported_characters(trimmed):
		return {
			"ok": false,
			"value": "",
			"message": "telegramAppUrl contains unsupported characters.",
		}
	var regex := RegEx.new()
	regex.compile("^https://t\\.me/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$")
	if regex.search(trimmed) == null:
		return {
			"ok": false,
			"value": "",
			"message": "telegramAppUrl must be a https://t.me/ link to a bot or named Mini App.",
		}
	return {"ok": true, "value": trimmed, "message": ""}


static func _parse_auth_path(value: Variant) -> Dictionary:
	if value == null or value == "":
		return {"ok": true, "value": DEFAULT_TELEGRAM_AUTH_PATH, "message": ""}
	if typeof(value) != TYPE_STRING:
		return {"ok": false, "value": "", "message": "telegramAuthPath must be a string."}
	var trimmed := String(value).strip_edges()
	if trimmed == "":
		return {"ok": true, "value": DEFAULT_TELEGRAM_AUTH_PATH, "message": ""}
	if (
		not trimmed.begins_with("/")
		or trimmed.begins_with("//")
		or _has_unsupported_characters(trimmed)
	):
		return {
			"ok": false,
			"value": "",
			"message": "telegramAuthPath must be an absolute path without unsupported characters.",
		}
	return {"ok": true, "value": trimmed, "message": ""}
