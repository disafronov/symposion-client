extends BrowserBridge

## In-memory browser integration boundary for tests.

var config_text := "{}"
var path := "/"
var origin_text := ""
var init_data := ""
var start_param := ""
var qr_url := ""
var qr_texts: Array[String] = []
var telegram_available_value := false
var storage: Dictionary = {}
var push_paths: Array[String] = []
var replace_paths: Array[String] = []
var activate_calls := 0
var path_changed := false


func config_json() -> String:
	return config_text


func set_config(value: Dictionary) -> void:
	config_text = JSON.stringify(value)


func current_path() -> String:
	return path


func push_path(new_path: String) -> void:
	push_paths.append(new_path)
	path = new_path


func replace_path(new_path: String) -> void:
	replace_paths.append(new_path)
	path = new_path


func origin() -> String:
	return origin_text


func consume_path_change() -> bool:
	if not path_changed:
		return false
	path_changed = false
	return true


func telegram_init_data() -> String:
	return init_data


func telegram_available() -> bool:
	return telegram_available_value


func telegram_start_param() -> String:
	return start_param


func activate_telegram() -> void:
	activate_calls += 1


func storage_get(key: String) -> String:
	return str(storage.get(key, ""))


func storage_set(key: String, value: String) -> void:
	storage[key] = value


func storage_remove(key: String) -> void:
	storage.erase(key)


func qr_data_url(text: String) -> String:
	qr_texts.append(text)
	return qr_url
