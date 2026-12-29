class_name WebBrowserBridge
extends BrowserBridge

## Web implementation backed by the helper functions in web/symposion.js.
## This script is loaded only when the Web platform feature is active.


static func _eval_string(expression: String) -> String:
	var value: Variant = JavaScriptBridge.eval(expression, true)
	if typeof(value) == TYPE_STRING:
		return value
	return ""


func config_json() -> String:
	return _eval_string("window.SymposionClient ? window.SymposionClient.configJson() : '{}'")


func current_path() -> String:
	return _eval_string("window.SymposionClient ? window.SymposionClient.currentPath() : '/'")


func push_path(path: String) -> void:
	(
		JavaScriptBridge
		. eval(
			"window.SymposionClient && window.SymposionClient.pushPath(%s)" % JSON.stringify(path),
			true,
		)
	)


func replace_path(path: String) -> void:
	(
		JavaScriptBridge
		. eval(
			(
				"window.SymposionClient && window.SymposionClient.replacePath(%s)"
				% JSON.stringify(path)
			),
			true,
		)
	)


func origin() -> String:
	return _eval_string("window.location ? window.location.origin : ''")


func consume_path_change() -> bool:
	var value: Variant = (
		JavaScriptBridge
		. eval(
			"window.SymposionClient ? window.SymposionClient.consumePathChange() : false",
			true,
		)
	)
	return typeof(value) == TYPE_BOOL and value


func telegram_init_data() -> String:
	return _eval_string("window.SymposionClient ? window.SymposionClient.telegramInitData() : ''")


func telegram_available() -> bool:
	var value: Variant = JavaScriptBridge.eval(
		"window.SymposionClient ? window.SymposionClient.telegramAvailable() : false", true
	)
	return typeof(value) == TYPE_BOOL and value


func telegram_start_param() -> String:
	return _eval_string("window.SymposionClient ? window.SymposionClient.telegramStartParam() : ''")


func activate_telegram() -> void:
	JavaScriptBridge.eval(
		"window.SymposionClient && window.SymposionClient.activateTelegram()", true
	)


func storage_get(key: String) -> String:
	return _eval_string(
		"window.SymposionClient ? window.SymposionClient.storageGet(%s) : ''" % JSON.stringify(key)
	)


func storage_set(key: String, value: String) -> void:
	(
		JavaScriptBridge
		. eval(
			(
				"window.SymposionClient && window.SymposionClient.storageSet(%s, %s)"
				% [JSON.stringify(key), JSON.stringify(value)]
			),
			true,
		)
	)


func storage_remove(key: String) -> void:
	(
		JavaScriptBridge
		. eval(
			(
				"window.SymposionClient && window.SymposionClient.storageRemove(%s)"
				% JSON.stringify(key)
			),
			true,
		)
	)


func qr_data_url(text: String) -> String:
	return _eval_string(
		"window.SymposionClient ? window.SymposionClient.qrDataUrl(%s) : ''" % JSON.stringify(text)
	)
