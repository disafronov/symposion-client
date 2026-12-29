extends "res://tests/test_case.gd"


func test_config_defaults_and_normalization() -> void:
	var result := ClientConfig.parse_json("{}")
	assert_true(result.ok)
	var config: ClientConfig = result.get("config")
	assert_eq(config.server_url, "")

	assert_eq(config.telegram_app_url, "")

	var custom := (
		ClientConfig
		. parse_json(
			(
				JSON
				. stringify(
					{
						"serverUrl": " https://server.test/ ",
						"telegramAppUrl": " https://t.me/symposion_bot/play/ ",
					}
				)
			)
		)
	)
	assert_true(custom.ok)
	var custom_config: ClientConfig = custom.get("config")
	assert_eq(custom_config.server_url, "https://server.test")

	assert_eq(custom_config.telegram_app_url, "https://t.me/symposion_bot/play")

	var main_app := ClientConfig.parse_json(
		JSON.stringify({"telegramAppUrl": "https://t.me/symposion_bot"})
	)
	assert_true(main_app.ok)
	assert_eq(
		(main_app.get("config") as ClientConfig).telegram_app_url,
		"https://t.me/symposion_bot",
	)


func test_config_rejects_invalid_values() -> void:
	assert_false(ClientConfig.parse_json("not-json").ok)
	assert_false(
		ClientConfig.parse_json(JSON.stringify({"serverUrl": 'https://server.test/?x="y'})).ok
	)
	assert_false(ClientConfig.parse_json(JSON.stringify({"serverUrl": 42})).ok)
	for app_url: Variant in [
		"http://t.me/symposion_bot",
		"https://evil.test/symposion_bot",
		"https://t.me/",
		"https://t.me/symposion_bot?startapp=x",
		"https://t.me/symposion_bot/play/extra",
		"https://t.me/symposion_bot/play#fragment",
		"https://t.me/symposion_bot/play with space",
		"https://t.me/symposion-bot",
		42,
	]:
		var result := ClientConfig.parse_json(JSON.stringify({"telegramAppUrl": app_url}))
		assert_false(result.ok, "telegram app url %s should be rejected" % str(app_url))


func test_config_build_invite_url() -> void:
	assert_eq(
		ClientConfig.build_invite_url("https://client.test/", "a/b?c"),
		"https://client.test/join/a%2Fb%3Fc",
	)
	assert_eq(
		ClientConfig.build_invite_url("https://client.test", "token-1"),
		"https://client.test/join/token-1",
	)
	assert_eq(
		(
			ClientConfig
			. build_invite_url(
				"https://client.test/",
				"a/b?c",
				"https://t.me/symposion_bot",
			)
		),
		"https://t.me/symposion_bot?startapp=join_YS9iP2M",
	)
	assert_eq(
		(
			ClientConfig
			. build_invite_url(
				"https://client.test/",
				"invite-token-1",
				"https://t.me/symposion_bot/play/",
			)
		),
		"https://t.me/symposion_bot/play?startapp=join_aW52aXRlLXRva2VuLTE",
	)
	assert_eq(
		ClientConfig.build_invite_url("https://client.test/", "a/b?c", "", "A7F2"),
		"https://client.test/join/A7F2/a%2Fb%3Fc",
	)
	assert_eq(
		(
			ClientConfig
			. build_invite_url(
				"https://client.test/",
				"invite-token-1",
				"https://t.me/symposion_bot/play/",
				"A7F2",
			)
		),
		(
			"https://t.me/symposion_bot/play?startapp="
			+ ClientRouter.invite_start_param("invite-token-1", "A7F2").uri_encode()
		),
	)


func test_protocol_endpoint_and_versions() -> void:
	assert_eq(
		ContractProtocol.endpoint("https://server.test/", "/protocol"),
		"https://server.test/v1/protocol",
	)
	assert_eq(ContractProtocol.parse_contract_version("1.2.3").get("major"), 1)
	assert_eq(ContractProtocol.parse_contract_version("1.2.3-rc.1").get("patch"), 3)
	assert_true(ContractProtocol.parse_contract_version("01.2.3").is_empty())
	assert_true(ContractProtocol.parse_contract_version("1.2").is_empty())
	assert_true(ContractProtocol.parse_contract_version(1).is_empty())


func test_protocol_compatibility_checks() -> void:
	var info := {
		"wire_version": 1,
		"contract_version": "1.0.0",
		"game_types": ["rock_paper_scissors"],
	}
	assert_true(ContractProtocol.check_protocol(info, 1).compatible)
	var wrong_wire := ContractProtocol.check_protocol(
		{"wire_version": 2, "contract_version": "1.0.0", "game_types": ["rock_paper_scissors"]}, 1
	)
	assert_false(wrong_wire.compatible)
	assert_contains(str(wrong_wire.message), "requires wire protocol version 1")
	var invalid_contract := ContractProtocol.check_protocol(
		{"wire_version": 1, "contract_version": "next", "game_types": ["rock_paper_scissors"]}, 1
	)
	assert_false(invalid_contract.compatible)
	assert_contains(str(invalid_contract.message), "unrecognized contract version")


func test_protocol_labels_and_conflicts() -> void:
	assert_eq(ContractProtocol.choice_label("rock"), "Rock")
	assert_eq(ContractProtocol.choice_label("Scissors"), "Scissors")
	assert_eq(ContractProtocol.choice_label("lizard"), "Lizard")
	assert_eq(ContractProtocol.choice_label(null), "")
	assert_eq(ContractProtocol.table_label("Table", "A7F2"), "Table (A7F2)")
	assert_eq(ContractProtocol.table_label("Friday Games", "A7F2"), "Friday Games (A7F2)")
	assert_eq(ContractProtocol.table_status_label("open"), "Open")
	assert_eq(ContractProtocol.table_status_label("closed"), "Closed")
	assert_eq(ContractProtocol.table_status_label("future_status"), "future_status")
	assert_eq(ContractProtocol.table_role_label("organizer"), "Organizer")
	assert_eq(ContractProtocol.table_role_label("member"), "Member")
	assert_eq(ContractProtocol.table_role_label("future_role"), "future_role")
	assert_eq(ContractProtocol.game_type_label("rock_paper_scissors"), "Rock Paper Scissors")
	assert_eq(ContractProtocol.game_type_label("future_game"), "future_game")
	assert_eq(ContractProtocol.game_status_label("completed"), "Completed")
	assert_eq(ContractProtocol.game_status_label("future_status"), "future_status")
	assert_eq(
		ContractProtocol.conflict_message("not_all_submitted", "fallback"),
		"Every player must submit a choice before the organiser can reveal them.",
	)
	assert_eq(ContractProtocol.conflict_message("unknown_reason", "fallback"), "fallback")
