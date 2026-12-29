class_name BrowserBridge
extends RefCounted

## Browser integration boundary for paths, storage, Telegram and QR rendering.
## The default implementation is a no-op for native/headless tests; Web builds
## replace it with WebBrowserBridge.


func config_json() -> String:
	return "{}"


func current_path() -> String:
	return "/"


func push_path(_path: String) -> void:
	pass


func replace_path(_path: String) -> void:
	pass


func origin() -> String:
	return ""


func consume_path_change() -> bool:
	return false


func telegram_init_data() -> String:
	return ""


## Whether the page runs inside the Telegram Mini App provider context.
func telegram_available() -> bool:
	return false


func telegram_start_param() -> String:
	return ""


func activate_telegram() -> void:
	pass


func storage_get(_key: String) -> String:
	return ""


func storage_set(_key: String, _value: String) -> void:
	pass


func storage_remove(_key: String) -> void:
	pass


func qr_data_url(_text: String) -> String:
	return ""
