class_name ClientConfig
extends RefCounted

## Runtime configuration injected as /config.js by the container entrypoint.

const UNSUPPORTED_CHARS: Array[String] = [" ", "\t", "\n", "\r", '"', "'", "<", ">", "\\"]

var server_url := ""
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
	var app_url_check := _parse_telegram_app_url(parsed.get("telegramAppUrl"))
	if not app_url_check.ok:
		return _failure(app_url_check.message)

	var config := ClientConfig.new()
	config.server_url = server_check.value
	config.telegram_app_url = app_url_check.value
	return {"ok": true, "config": config, "message": ""}


static func build_invite_url(
	origin: String, token: String, telegram_app_url: String = "", public_id: String = ""
) -> String:
	if telegram_app_url != "":
		var app_base := telegram_app_url
		while app_base.ends_with("/"):
			app_base = app_base.left(-1)
		return (
			app_base + "?startapp=" + ClientRouter.invite_start_param(token, public_id).uri_encode()
		)
	var base := origin
	while base.ends_with("/"):
		base = base.left(-1)
	return base + ClientRouter.invite_path(token, public_id)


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
