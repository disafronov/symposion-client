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
	assert_eq(ContractProtocol.WIRE_VERSION, 3)
	assert_eq(ContractProtocol.WIRE_PATH, "/api/v3")
	assert_eq(ContractProtocol.PINNED_CONTRACT_RELEASE, "4.0.0")
	assert_eq(ContractMetadata.WIRE_VERSION, ContractProtocol.WIRE_VERSION)
	assert_eq(ContractMetadata.WIRE_PATH, ContractProtocol.WIRE_PATH)
	assert_eq(ContractMetadata.PINNED_CONTRACT_RELEASE, ContractProtocol.PINNED_CONTRACT_RELEASE)
	assert_eq(ContractMetadata.FIELD_TYPES, ContractProtocol.FIELD_TYPES)
	assert_eq(ContractMetadata.RESPONSE_VISIBILITIES, ContractProtocol.RESPONSE_VISIBILITIES)
	assert_eq(ContractMetadata.REQUEST_STATUSES, ContractProtocol.REQUEST_STATUSES)
	assert_eq(ContractMetadata.TABLE_STATUSES, ["open", "closed"])
	assert_eq(ContractMetadata.MEMBER_ROLES, ["host", "member"])
	assert_eq(ContractProtocol.CONFLICT_MESSAGES.size(), ContractMetadata.CONFLICT_REASONS.size())
	for reason: String in ContractMetadata.CONFLICT_REASONS:
		assert_true(ContractProtocol.CONFLICT_MESSAGES.has(reason))
	assert_eq(ContractProtocol.WIRE_PATH, "/api/v%d" % ContractProtocol.WIRE_VERSION)
	assert_eq(
		ContractProtocol.endpoint("https://server.test", "/protocol"),
		"https://server.test" + ContractProtocol.WIRE_PATH + "/protocol"
	)
	assert_eq(
		ContractProtocol.endpoint("https://server.test/", "/protocol"),
		"https://server.test/api/v3/protocol",
	)
	assert_eq(
		ContractProtocol.endpoint("https://server.test", "/tables"),
		"https://server.test/api/v3/tables",
	)
	assert_eq(
		ContractProtocol.endpoint("https://server.test///", "/protocol"),
		"https://server.test/api/v3/protocol",
	)
	assert_eq(ContractProtocol.parse_contract_version("3.0.0").get("major"), 3)
	assert_eq(ContractProtocol.parse_contract_version("3.2.3-rc.1").get("patch"), 3)
	assert_true(ContractProtocol.parse_contract_version("03.0.0").is_empty())
	assert_true(ContractProtocol.parse_contract_version("3.0").is_empty())
	assert_true(ContractProtocol.parse_contract_version(3).is_empty())


func test_protocol_compatibility_checks() -> void:
	var info := {
		"wire_version": 3,
		"contract_version": "3.0.0",
		"field_types": ["single_choice", "free_text"],
		"response_visibilities": ["hidden_until_reveal", "host_visible"],
	}
	assert_true(ContractProtocol.check_protocol(info, 3).compatible)
	var wrong_wire := (
		ContractProtocol
		. check_protocol(
			{
				"wire_version": 2,
				"contract_version": "3.0.0",
				"field_types": ["single_choice", "free_text"],
				"response_visibilities": ["hidden_until_reveal", "host_visible"],
			},
			3,
		)
	)
	assert_false(wrong_wire.compatible)
	assert_contains(str(wrong_wire.message), "requires wire protocol version 3")
	var future_contract := (
		ContractProtocol
		. check_protocol(
			{
				"wire_version": 3,
				"contract_version": "3.1.0",
				"field_types": ["single_choice", "free_text", "composite"],
				"response_visibilities": ["hidden_until_reveal", "host_visible", "future"],
			},
			3,
		)
	)
	assert_true(future_contract.compatible)
	var invalid_contract := (
		ContractProtocol
		. check_protocol(
			{
				"wire_version": 3,
				"contract_version": "next",
				"field_types": ["single_choice", "free_text"],
				"response_visibilities": ["hidden_until_reveal", "host_visible"],
			},
			3,
		)
	)
	assert_false(invalid_contract.compatible)
	assert_contains(str(invalid_contract.message), "unrecognized contract version")
	var missing_field := (
		ContractProtocol
		. check_protocol(
			{
				"wire_version": 3,
				"contract_version": "3.0.0",
				"field_types": ["single_choice"],
				"response_visibilities": ["hidden_until_reveal", "host_visible"],
			},
			3,
		)
	)
	assert_false(missing_field.compatible)
	assert_contains(str(missing_field.message), "free_text")
	var missing_visibility := (
		ContractProtocol
		. check_protocol(
			{
				"wire_version": 3,
				"contract_version": "3.0.0",
				"field_types": ["single_choice", "free_text"],
				"response_visibilities": ["hidden_until_reveal"],
			},
			3,
		)
	)
	assert_false(missing_visibility.compatible)
	assert_contains(str(missing_visibility.message), "host_visible")


func test_protocol_labels_and_conflicts() -> void:
	assert_eq(ContractProtocol.table_label("Table", "A7F2"), "Table (A7F2)")
	assert_eq(ContractProtocol.table_label("Friday Games", "A7F2"), "Friday Games (A7F2)")
	assert_eq(ContractProtocol.table_status_label("open"), "Open")
	assert_eq(ContractProtocol.table_status_label("closed"), "Closed")
	assert_eq(ContractProtocol.table_role_label("host"), "Host")
	assert_eq(ContractProtocol.table_role_label("member"), "Member")
	assert_eq(ContractProtocol.table_role_label("future_role"), "future_role")
	assert_eq(ContractProtocol.request_status_label("open"), "Open")
	assert_eq(ContractProtocol.request_status_label("closed"), "Responses closed")
	assert_eq(ContractProtocol.request_status_label("revealed"), "Revealed")
	assert_eq(ContractProtocol.request_status_label("cancelled"), "Cancelled")
	assert_eq(
		ContractProtocol.response_visibility_label("hidden_until_reveal"), "Private until reveal"
	)
	assert_eq(ContractProtocol.response_visibility_label("host_visible"), "Host can view responses")
	assert_eq(ContractProtocol.field_type_label("single_choice"), "Single choice")
	assert_eq(ContractProtocol.field_type_label("free_text"), "Free text")
	assert_true(ContractProtocol.is_known_response_visibility("hidden_until_reveal"))
	assert_true(ContractProtocol.is_known_response_visibility("host_visible"))
	assert_false(ContractProtocol.is_known_response_visibility("future_visibility"))
	assert_eq(
		ContractProtocol.conflict_message("response_locked", "fallback"),
		"Your response is already locked in.",
	)
	assert_eq(
		ContractProtocol.conflict_message("request_state_invalid", "fallback"),
		"This request is no longer accepting that action.",
	)
	assert_eq(
		ContractProtocol.conflict_message("host_must_close", "fallback"),
		"The host must close the table instead of leaving.",
	)
	assert_eq(ContractProtocol.conflict_message("unknown_reason", "fallback"), "fallback")


func test_bundled_profiles_load_generically() -> void:
	var loaded := HostProfileToolkit.load_directory()
	assert_true(loaded.ok)
	var profiles: Array = loaded.profiles
	assert_eq(profiles.size(), 1)
	var profile: Dictionary = profiles[0]
	assert_eq(profile.profile_id, "rock_paper_scissors")
	assert_eq(profile.builtin, true)
	assert_eq(profile.host_participation, "optional")
	assert_eq(profile.minimum_recipients, 2)
	assert_eq(
		profile.host_participation_explanation,
		"Choose whether you also participate as a recipient.",
	)
	var template: Dictionary = profile.request_template
	assert_eq(template.title, "Rock, paper, scissors")
	assert_eq(template.content, "Choose rock, paper or scissors.")
	assert_eq(template.response_visibility, "hidden_until_reveal")
	assert_eq(template.fields.size(), 1)
	var field: Dictionary = template.fields[0]
	assert_eq(field.type, "single_choice")
	assert_eq(field.key, "choice")
	assert_eq(field.label, "Choose your move")
	assert_eq(field.options.size(), 3)
	assert_eq(field.options[0].value, "rock")
	assert_eq(field.options[1].value, "paper")
	assert_eq(field.options[2].value, "scissors")


func test_profile_artifact_validation_and_declarative_composition() -> void:
	var generic := {
		"artifact_version": 1,
		"profile":
		{
			"profile_id": "character_prompt",
			"name": "Character prompt",
			"description": "A generic free-text prompt.",
			"builtin": true,
			"request_template":
			{
				"title": "Describe your character",
				"content": "Reply with a short background.",
				"fields":
				[
					{
						"type": "free_text",
						"key": "background",
						"label": "Background",
						"max_length": 300,
					}
				],
				"response_visibility": "host_visible",
			},
			"host_participation": "required",
			"host_participation_explanation": "The host also fills in a character.",
			"minimum_recipients": 1,
		},
	}
	var parsed := HostProfileToolkit.parse_profile(generic)
	assert_true(parsed.ok)
	var profile: Dictionary = parsed.value
	var required_state := HostProfileToolkit.host_participation_state(profile, false)
	assert_true(required_state.checked)
	assert_true(required_state.disabled)
	assert_eq(required_state.explanation, "The host also fills in a character.")
	var table := {
		"table_id": "tbl-1",
		"host_id": "pt-host",
		"members":
		[
			{"participant_id": "pt-host", "role": "host"},
			{"participant_id": "pt-alice", "role": "member"},
			{"participant_id": "pt-bob", "role": "member"},
		],
	}
	var composed := HostProfileToolkit.compose_request(profile, table, ["pt-bob"], false)
	assert_true(composed.ok)
	var payload: Dictionary = composed.payload
	assert_eq(payload.title, "Describe your character")
	assert_eq(payload.content, "Reply with a short background.")
	assert_eq(payload.response_visibility, "host_visible")
	assert_eq(payload.recipients, ["pt-host", "pt-bob"])
	assert_eq(payload.fields[0].type, "free_text")
	assert_false(payload.has("profile_id"))
	assert_false(payload.has("host_participation"))
	assert_false(payload.has("minimum_recipients"))
	assert_false(payload.has("game_type"))

	var prohibited_artifact := generic.duplicate(true)
	prohibited_artifact.profile.profile_id = "host_prohibited"
	prohibited_artifact.profile.host_participation = "prohibited"
	prohibited_artifact.profile.minimum_recipients = 2
	var prohibited := HostProfileToolkit.parse_profile(prohibited_artifact)
	assert_true(prohibited.ok)
	var prohibited_state := HostProfileToolkit.host_participation_state(prohibited.value, true)
	assert_false(prohibited_state.checked)
	assert_true(prohibited_state.disabled)
	var excluded := HostProfileToolkit.compose_request(
		prohibited.value, table, ["pt-host", "pt-alice", "pt-bob"], true
	)
	assert_true(excluded.ok)
	assert_eq(excluded.payload.recipients, ["pt-alice", "pt-bob"])
	var insufficient := HostProfileToolkit.compose_request(
		prohibited.value, table, ["pt-alice"], true
	)
	assert_false(insufficient.ok)
	assert_contains(str(insufficient.message), "at least 2 recipients")
	var non_member := HostProfileToolkit.compose_request(
		prohibited.value, table, ["pt-dave", "pt-alice"], false
	)
	assert_false(non_member.ok)

	var invalid_artifact := generic.duplicate(true)
	invalid_artifact.profile.request_template.fields = []
	assert_false(HostProfileToolkit.parse_profile(invalid_artifact).ok)
	invalid_artifact = generic.duplicate(true)
	invalid_artifact.profile.host_participation = "sometimes"
	assert_false(HostProfileToolkit.parse_profile(invalid_artifact).ok)
	invalid_artifact = generic.duplicate(true)
	invalid_artifact.profile.minimum_recipients = 0
	assert_false(HostProfileToolkit.parse_profile(invalid_artifact).ok)

	var unsupported_visibility := generic.duplicate(true)
	unsupported_visibility.profile.request_template.response_visibility = "future_visibility"
	var parsed_future := HostProfileToolkit.parse_profile(unsupported_visibility)
	assert_true(parsed_future.ok)
	var rejected_compose := HostProfileToolkit.compose_request(
		parsed_future.value, table, ["pt-alice"], false
	)
	assert_false(rejected_compose.ok)
	assert_contains(str(rejected_compose.message), "does not support")


func test_rps_profile_composes_generic_request_as_manual_equivalent() -> void:
	var loaded := HostProfileToolkit.load_directory()
	var profile: Dictionary = loaded.profiles[0]
	var table := {
		"table_id": "tbl-1",
		"host_id": "pt-host",
		"members":
		[
			{"participant_id": "pt-host", "role": "host"},
			{"participant_id": "pt-alice", "role": "member"},
			{"participant_id": "pt-bob", "role": "member"},
		],
	}
	var defaults := HostProfileToolkit.default_recipient_ids(profile, table, true)
	assert_eq(defaults, ["pt-host", "pt-alice", "pt-bob"])
	var observer_defaults := HostProfileToolkit.default_recipient_ids(profile, table, false)
	assert_eq(observer_defaults, ["pt-alice", "pt-bob"])
	var composed := HostProfileToolkit.compose_request(
		profile, table, ["pt-alice", "pt-bob"], false
	)
	assert_true(composed.ok)
	var payload: Dictionary = composed.payload
	assert_eq(payload.recipients, ["pt-alice", "pt-bob"])
	assert_eq(payload.title, "Rock, paper, scissors")
	assert_eq(payload.response_visibility, "hidden_until_reveal")
	assert_eq(payload.fields[0].key, "choice")
	assert_eq(payload.fields[0].type, "single_choice")
	assert_false(payload.has("profile_id"))
	assert_false(payload.has("profile"))
	assert_false(payload.has("game_type"))
	var too_few := HostProfileToolkit.compose_request(profile, table, ["pt-alice"], false)
	assert_false(too_few.ok)
	assert_contains(str(too_few.message), "at least 2 recipients")
	var host_as_recipient := HostProfileToolkit.compose_request(profile, table, ["pt-alice"], true)
	assert_true(host_as_recipient.ok)
	assert_eq(host_as_recipient.payload.recipients, ["pt-host", "pt-alice"])
	assert_true(ContractValidate.expect_request_field(host_as_recipient.payload.fields[0]).ok)
