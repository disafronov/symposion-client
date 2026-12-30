class_name TelegramIntegration
extends AuthChannel

## Telegram Mini App integration channel. It reads Telegram init data through
## the browser bridge and exchanges it at the deployment-specific auth endpoint
## for an opaque bearer session. No Telegram data enters `/api/v3` payloads.

const DEFAULT_AUTH_PATH := "/api/v1/auth/telegram"

var _bridge: BrowserBridge
var _transport: Object
var _auth_url: String


func _init(
	bridge: BrowserBridge,
	transport: Object,
	server_url: String,
	auth_path: String = DEFAULT_AUTH_PATH
) -> void:
	_bridge = bridge
	_transport = transport
	var base := server_url
	while base.ends_with("/"):
		base = base.left(-1)
	_auth_url = base + auth_path


func activate() -> void:
	_bridge.activate_telegram()


func init_data() -> String:
	return _bridge.telegram_init_data()


func is_embedded() -> bool:
	return _bridge.telegram_available()


func launch_invite_token() -> String:
	return str(ClientRouter.parse_start_target(_bridge.telegram_start_param()).get("token", ""))


func launch_invite_public_id() -> String:
	return str(ClientRouter.parse_start_target(_bridge.telegram_start_param()).get("public_id", ""))


func authenticate(init_data_value: String) -> ContractResult:
	var trimmed := init_data_value.strip_edges()
	if trimmed == "":
		return ContractResult.failure(0, "invalid_request", "Telegram init data is missing.")
	var raw: ContractResult = await _transport.request_json(
		"POST", _auth_url, {"init_data": trimmed}, ""
	)
	if not raw.ok:
		return raw
	var checked := ContractValidate.expect_auth_session(raw.data)
	if not checked.ok:
		return ContractResult.failure(raw.status, "invalid_response", checked.message)
	return ContractResult.success(raw.status, checked.value)
