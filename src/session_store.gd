class_name SessionStore
extends RefCounted

## Persists the server-issued bearer session through the browser storage
## boundary so a reload or reconnect keeps the user signed in. A stored session
## is bound to its `user.id`; callers must verify the current integration
## identity through the auth channel before reusing it.

const STORAGE_KEY := "symposion.session.v1"


static func load_session(bridge: BrowserBridge) -> Dictionary:
	var raw := bridge.storage_get(STORAGE_KEY)
	if raw == "":
		return {}
	var parser := JSON.new()
	if parser.parse(raw) != OK:
		clear_session(bridge)
		return {}
	var checked := ContractValidate.expect_auth_session(parser.data)
	if not checked.ok:
		clear_session(bridge)
		return {}
	var session: Dictionary = checked.value
	if _is_expired(session.get("expires_at")):
		clear_session(bridge)
		return {}
	return session


static func save_session(bridge: BrowserBridge, session: Dictionary) -> void:
	var checked := ContractValidate.expect_auth_session(session)
	if not checked.ok:
		return
	bridge.storage_set(STORAGE_KEY, JSON.stringify(checked.value))


static func clear_session(bridge: BrowserBridge) -> void:
	bridge.storage_remove(STORAGE_KEY)


static func _is_expired(expires_at: Variant) -> bool:
	if typeof(expires_at) != TYPE_STRING:
		return false
	var text := String(expires_at).strip_edges()
	if text == "":
		return false
	if text.ends_with("Z"):
		text = text.left(-1)
	var unix_time := Time.get_unix_time_from_datetime_string(text)
	if unix_time <= 0.0:
		return false
	return unix_time <= Time.get_unix_time_from_system()
