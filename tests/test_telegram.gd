extends "res://tests/test_case.gd"

const FakeBridge = preload("res://tests/helpers/fake_bridge.gd")
const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const ScriptedTransport = preload("res://tests/helpers/scripted_transport.gd")


func test_telegram_adapter_is_separate_integration_channel() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.init_data = "init-alice"
	var fake = FakeContract.new()
	var adapter := TelegramIntegration.new(
		bridge, fake, "https://server.test/", "/api/v1/auth/telegram"
	)
	adapter.activate()
	assert_eq(bridge.activate_calls, 1)
	assert_eq(adapter.init_data(), "init-alice")
	assert_false(adapter.is_embedded())
	bridge.telegram_available_value = true
	assert_true(adapter.is_embedded())

	var result: ContractResult = await adapter.authenticate("  init-alice  ")
	assert_true(result.ok)
	assert_eq(result.data.get("user").get("id"), "pt-alice")
	assert_eq(fake.requests[0].url, "https://server.test/api/v1/auth/telegram")
	assert_eq(fake.requests[0].method, "POST")
	assert_eq(fake.requests[0].body, {"init_data": "init-alice"})
	assert_eq(fake.requests[0].token, "")


func test_telegram_adapter_errors_and_custom_path() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	var fake = FakeContract.new()
	var adapter := TelegramIntegration.new(bridge, fake, "https://server.test", "/v1/auth/telegram")
	var empty: ContractResult = await adapter.authenticate("   ")
	assert_false(empty.ok)
	assert_eq(empty.code, "invalid_request")
	assert_true(fake.requests.is_empty())

	var rejected: ContractResult = await adapter.authenticate("unknown")
	assert_false(rejected.ok)
	assert_eq(rejected.status, 401)
	assert_eq(fake.requests[0].url, "https://server.test/v1/auth/telegram")

	var bad_transport = ScriptedTransport.new()
	bad_transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.success(
			200,
			{
				"access_token": "token",
				"token_type": "Custom",
				"user": {"id": "u", "display_name": "U"}
			}
		)
	var bad_adapter := TelegramIntegration.new(
		bridge, bad_transport, "https://server.test", "/api/v1/auth/telegram"
	)
	var invalid: ContractResult = await bad_adapter.authenticate("init")
	assert_false(invalid.ok)
	assert_eq(invalid.code, "invalid_response")


func test_telegram_adapter_parses_start_param() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	var fake = FakeContract.new()
	var adapter := TelegramIntegration.new(bridge, fake, "https://server.test")
	assert_eq(adapter.launch_invite_token(), "")
	assert_eq(adapter.launch_invite_public_id(), "")
	bridge.start_param = ClientRouter.invite_start_param("invite-token-1")
	assert_eq(adapter.launch_invite_token(), "invite-token-1")
	assert_eq(adapter.launch_invite_public_id(), "")
	bridge.start_param = ClientRouter.invite_start_param("invite-token-1", "A7F2")
	assert_eq(adapter.launch_invite_token(), "invite-token-1")
	assert_eq(adapter.launch_invite_public_id(), "A7F2")
	bridge.start_param = "other_aW52aXRlLXRva2VuLTE"
	assert_eq(adapter.launch_invite_token(), "")
	assert_eq(adapter.launch_invite_public_id(), "")
	bridge.start_param = "join_not valid"
	assert_eq(adapter.launch_invite_token(), "")
	assert_eq(adapter.launch_invite_public_id(), "")


func test_qr_provider_renders_png_texture_and_caches() -> void:
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var png_data := Marshalls.raw_to_base64(image.save_png_to_buffer())
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.qr_url = "data:image/png;base64," + png_data
	var provider := QrProvider.new(bridge)
	var url := "https://client.test/join/invite-token-1"
	var texture := provider.texture_for(url)
	assert_not_null(texture)
	assert_eq(provider.texture_for(url), texture)
	assert_null(provider.texture_for(""))


func test_qr_provider_handles_invalid_data() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.qr_url = "data:image/png;base64,AAAA"
	var provider := QrProvider.new(bridge)
	assert_null(provider.texture_for("https://client.test/join/x"))
	bridge.qr_url = ""
	assert_null(provider.texture_for("https://client.test/join/y"))


func test_default_browser_bridge_is_a_safe_no_op() -> void:
	var bridge := BrowserBridge.new()
	assert_eq(bridge.config_json(), "{}")
	assert_eq(bridge.current_path(), "/")
	assert_eq(bridge.origin(), "")
	assert_eq(bridge.telegram_init_data(), "")
	assert_false(bridge.telegram_available())
	assert_eq(bridge.telegram_start_param(), "")
	assert_eq(bridge.storage_get("key"), "")
	assert_eq(bridge.qr_data_url("text"), "")
	assert_false(bridge.consume_path_change())
	bridge.push_path("/x")
	bridge.replace_path("/y")
	bridge.activate_telegram()
	bridge.storage_set("key", "value")
	bridge.storage_remove("key")
