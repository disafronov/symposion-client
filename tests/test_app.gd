extends "res://tests/test_case.gd"

const FakeBridge = preload("res://tests/helpers/fake_bridge.gd")
const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const FakeAuth = preload("res://tests/helpers/fake_auth.gd")
const GatedTransport = preload("res://tests/helpers/gated_transport.gd")


func _make_app(
	wire_version: int = 3,
	contract_version: String = "3.0.0",
	field_types: Array = ["single_choice", "free_text"],
	response_visibilities: Array = ["hidden_until_reveal", "host_visible"],
	init_data: String = "init-alice",
	auth_result: ContractResult = null
) -> Dictionary:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.set_config({"serverUrl": "https://server.test"})
	var fake = FakeContract.new()
	fake.wire_version = wire_version
	fake.contract_version = contract_version
	fake.field_types = field_types.duplicate()
	fake.response_visibilities = response_visibilities.duplicate()
	var auth = FakeAuth.new()
	auth.init_data_value = init_data
	if auth_result != null:
		auth.result = auth_result
	else:
		auth.result = FakeAuth.session_for("pt-alice", "Alice")
	var app := SymposionApp.new(bridge, fake, auth)
	return {"app": app, "bridge": bridge, "fake": fake, "auth": auth}


func _bob_app(fake: Object, path: String = "/") -> Dictionary:
	var bridge: BrowserBridge = _bob_telegram_bridge(path)
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	var app := SymposionApp.new(bridge, fake, auth)
	return {"app": app, "bridge": bridge, "auth": auth}


func _bob_telegram_bridge(path: String = "/", start_param: String = "") -> BrowserBridge:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.path = path
	bridge.init_data = "init-bob"
	bridge.start_param = start_param
	bridge.set_config({"serverUrl": "https://server.test"})
	return bridge


func _accept_request_count(fake: Object) -> int:
	var count := 0
	for request: Dictionary in fake.requests:
		if str(request.get("url", "")).ends_with("/api/v3/invitations/accept"):
			count += 1
	return count


func _setup_table(
	fake: Object, host_id: String = "pt-alice", members: Array = ["pt-bob", "pt-carol"]
) -> Dictionary:
	var host_token: String = fake.token_for(host_id)
	var table_result: ContractResult = fake.api("POST", "/api/v3/tables", host_token)
	var table_id := str(table_result.data.get("table_id", ""))
	var invite_result: ContractResult = fake.api(
		"POST", "/api/v3/tables/%s/invitations" % table_id, host_token
	)
	var token := str(invite_result.data.get("token", ""))
	for member_id: Variant in members:
		(
			fake
			. api(
				"POST",
				"/api/v3/invitations/accept",
				fake.token_for(str(member_id)),
				{"token": token},
			)
		)
	return {"table_id": table_id, "token": token}


func _manual_payload(recipients: Array, visibility: String = "host_visible") -> Dictionary:
	return {
		"title": "Character sheet",
		"content": "Fill in your character form fields.",
		"fields":
		[
			{"type": "free_text", "key": "name", "label": "Character name", "max_length": 80},
			{
				"type": "single_choice",
				"key": "class",
				"label": "Class",
				"options":
				[
					{"value": "warrior", "label": "Warrior"},
					{"value": "mage", "label": "Mage"},
				],
			},
		],
		"recipients": recipients,
		"response_visibility": visibility,
	}


func test_authenticates_with_channel_and_shows_home() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	var auth = env.auth
	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_eq(auth.activate_calls, 1)
	assert_eq(auth.authenticate_calls, ["init-alice"])
	assert_eq(str(app.session.get("access_token", "")), "token-pt-alice")
	assert_ne(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_eq(fake.requests[0].url, "https://server.test/api/v3/protocol")
	assert_eq(fake.requests[0].token, "")


func test_prompts_auth_without_session_or_init_data() -> void:
	var env := _make_app(
		3, "3.0.0", ["single_choice", "free_text"], ["hidden_until_reveal", "host_visible"], ""
	)
	var app: SymposionApp = env.app
	var auth = env.auth
	await app.start()
	assert_eq(app.screen_kind, "auth")
	assert_true(auth.authenticate_calls.is_empty())
	await app.retry_auth()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, "Open this page inside Telegram to sign in.")


func test_reports_invalid_telegram_credential() -> void:
	var env := _make_app(
		3,
		"3.0.0",
		["single_choice", "free_text"],
		["hidden_until_reveal", "host_visible"],
		"init-unknown",
		ContractResult.failure(401, "unauthorized", "Invalid Telegram init data."),
	)
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	await app.start()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TELEGRAM_CREDENTIAL_INVALID)
	assert_contains(app.screen_message, "reopen")
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_rejects_incompatible_protocol_and_missing_capabilities() -> void:
	var incompatible_env := _make_app()
	var incompatible_app: SymposionApp = incompatible_env.app
	var incompatible_fake = incompatible_env.fake
	incompatible_fake.wire_version = 2
	await incompatible_app.start()
	assert_eq(incompatible_app.screen_kind, "fatal")
	assert_eq(incompatible_app.screen_title, "Incompatible server protocol")
	assert_eq(incompatible_fake.requests.size(), 1)
	assert_eq(incompatible_fake.requests[0].url, "https://server.test/api/v3/protocol")

	var missing_field_env := _make_app()
	var missing_field_app: SymposionApp = missing_field_env.app
	missing_field_env.fake.field_types = ["single_choice"]
	await missing_field_app.start()
	assert_eq(missing_field_app.screen_kind, "fatal")
	assert_eq(missing_field_app.screen_title, "Incompatible server protocol")
	assert_contains(missing_field_app.screen_message, "free_text")

	var missing_visibility_env := _make_app()
	var missing_visibility_app: SymposionApp = missing_visibility_env.app
	missing_visibility_env.fake.response_visibilities = ["hidden_until_reveal"]
	await missing_visibility_app.start()
	assert_eq(missing_visibility_app.screen_kind, "fatal")
	assert_contains(missing_visibility_app.screen_message, "host_visible")


func test_empty_server_url_uses_page_origin() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.set_config({})
	var fake = FakeContract.new()
	var auth = FakeAuth.new()
	auth.init_data_value = "init-alice"
	auth.result = FakeAuth.session_for("pt-alice", "Alice")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(fake.requests[0].url, "https://client.test/api/v3/protocol")


func test_configuration_error_is_fatal_without_requests() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.set_config({"serverUrl": "bad url"})
	var fake = FakeContract.new()
	var app := SymposionApp.new(bridge, fake)
	await app.start()
	assert_eq(app.screen_kind, "fatal")
	assert_eq(app.screen_title, "Configuration error")
	assert_true(fake.requests.is_empty())


func test_create_table_profile_requests_reveal_and_repeat() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.is_host(), true)
	assert_eq(app.bundled_profiles.size(), 1)
	assert_true(app.profiles_loaded)
	var table_id := str(app.table.get("table_id", ""))
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-carol"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	assert_eq(app.table.get("members").size(), 3)
	assert_eq(app.request.size(), 0)
	await app.compose_from_profile("rock_paper_scissors", ["pt-bob", "pt-carol"], true)
	assert_true(app.notice == "")
	assert_eq(app.request.get("request_id"), "req-1")
	assert_eq(app.request.get("recipients"), ["pt-alice", "pt-bob", "pt-carol"])
	assert_eq(app.request.get("response_visibility"), "hidden_until_reveal")
	assert_eq(app.requests.size(), 1)

	var bob_env := _bob_app(fake, "/tables/%s" % table_id)
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_true(bob_app.bundled_profiles.is_empty())
	assert_false(bob_app.profiles_loaded)
	assert_eq(bob_app.request.get("request_id"), "req-1")
	assert_eq(bob_app.request.get("fields").size(), 1)
	assert_eq(bob_app.request.get("you").get("is_recipient"), true)
	await bob_app.submit_response({"choice": "paper"})
	assert_eq(bob_app.request.get("status"), "open")
	assert_eq(bob_app.request.get("you").get("responded"), true)
	assert_eq(bob_app.request.responses[1].content, {"choice": "paper"})
	assert_null(bob_app.request.responses[0].content)

	await app.poll()
	assert_eq(app.request.responses[1].responded, true)
	assert_null(app.request.responses[1].content)
	assert_eq(app.request.you.responded, false)

	var carol_env := _bob_app(fake, "/tables/%s" % table_id)
	carol_env.auth.init_data_value = "init-carol"
	carol_env.auth.result = FakeAuth.session_for("pt-carol", "Carol")
	var carol_app: SymposionApp = carol_env.app
	await carol_app.start()
	await carol_app.submit_response({"choice": "scissors"})
	assert_eq(carol_app.request.responses[2].content, {"choice": "scissors"})
	assert_null(carol_app.request.responses[1].content)

	await app.submit_response({"choice": "rock"})
	assert_eq(app.request.responses[0].content, {"choice": "rock"})
	await app.reveal_request()
	assert_eq(app.request.get("status"), "revealed")
	assert_eq(app.request.responses[0].content, {"choice": "rock"})
	assert_eq(app.request.responses[1].content, {"choice": "paper"})
	assert_false(app.request.has("result"))
	await app.poll()
	assert_eq(app.request.get("status"), "revealed")

	await app.compose_from_profile("rock_paper_scissors", ["pt-bob", "pt-carol"], true)
	assert_eq(app.request.get("request_id"), "req-2")
	assert_eq(app.request.get("status"), "open")
	assert_eq(app.requests.size(), 2)
	assert_eq(app.request.responses[0].responded, false)


func test_manual_request_equivalent_and_host_visible() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "host_visible"))
	assert_true(app.notice == "")
	assert_eq(app.request.get("title"), "Character sheet")
	assert_eq(app.request.get("fields").size(), 2)
	assert_eq(app.request.get("response_visibility"), "host_visible")
	assert_eq(app.request.get("recipients"), ["pt-bob"])

	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	assert_eq(bob_app.request.responses[0].content, {"name": "Bob", "class": "mage"})
	await app.poll()
	assert_eq(app.request.you.is_recipient, false)
	assert_eq(app.request.responses[0].content, {"name": "Bob", "class": "mage"})
	await app.submit_response({"name": "Alice", "class": "warrior"})
	assert_true(app.request.you.responded == false)
	assert_eq(app.notice, "")
	await app.close_request()
	assert_eq(app.request.get("status"), "closed")
	await app.reveal_request()
	assert_eq(app.request.get("status"), "revealed")


func test_host_participation_control_and_profile_constraints() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-carol"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	var profile: Dictionary = app.bundled_profiles[0]
	await app.compose_from_profile("rock_paper_scissors", ["pt-bob"], false)
	assert_true(app.request.is_empty())
	assert_contains(app.notice, "at least 2 recipients")
	await app.compose_from_profile("rock_paper_scissors", ["pt-bob", "pt-carol"], false)
	assert_true(app.notice == "")
	assert_eq(app.request.get("recipients"), ["pt-bob", "pt-carol"])
	assert_eq(app.request.you.get("is_recipient"), false)
	await app.compose_from_profile("rock_paper_scissors", ["pt-bob"], true)
	assert_true(app.notice == "")
	assert_eq(app.request.get("recipients"), ["pt-alice", "pt-bob"])
	assert_eq(app.request.you.get("is_recipient"), true)
	var required_profile := {
		"profile_id": "fixed_required",
		"name": "Fixed required",
		"description": "Test profile.",
		"builtin": true,
		"request_template": profile.request_template,
		"host_participation": "required",
		"host_participation_explanation": "The host always participates.",
		"minimum_recipients": 2,
	}
	app.bundled_profiles.append(required_profile)
	await app.compose_from_profile("fixed_required", ["pt-bob"], false)
	assert_true(app.notice == "")
	assert_eq(app.request.get("recipients"), ["pt-alice", "pt-bob"])
	assert_eq(app.request.you.get("is_recipient"), true)
	var prohibited_profile := required_profile.duplicate(true)
	prohibited_profile.profile_id = "fixed_prohibited"
	prohibited_profile.host_participation = "prohibited"
	prohibited_profile.host_participation_explanation = "The host observes only."
	prohibited_profile.minimum_recipients = 1
	app.bundled_profiles.append(prohibited_profile)
	await app.compose_from_profile("fixed_prohibited", ["pt-bob"], true)
	assert_true(app.notice == "")
	assert_eq(app.request.get("recipients"), ["pt-bob"])
	assert_eq(app.request.you.get("is_recipient"), false)


func test_rename_and_member_profiles_on_refresh() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.rename_table("Friday Games")
	assert_eq(app.table.get("name"), "Friday Games")
	assert_eq(app.table.get("public_id"), "A7F2")
	assert_eq(app.table.get("host_id"), "pt-alice")
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.table.get("name"), "Friday Games")
	await view_after_refresh(bob_app, fake)
	assert_eq(bob_app.notice, "")


func view_after_refresh(app: SymposionApp, fake: Object) -> void:
	var host_client := ContractClient.new(fake, "https://server.test")
	host_client.set_token(fake.token_for("pt-alice"))
	await host_client.rename_table("tbl-1", "Games Night")
	await app.poll()
	assert_eq(app.table.get("name"), "Games Night")
	assert_eq(app.table.get("members")[0].get("display_name"), "Alice")
	assert_eq(app.table.get("members")[0].get("username"), "alice_w")
	assert_eq(app.table.get("members")[1].get("display_name"), "Bob")
	assert_eq(app.table.get("members")[1].get("role"), "member")


func test_join_via_link_and_telegram_launch() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	var bob_env := _bob_app(fake, "/join/A7F2/invite-token-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("table_id"), "tbl-1")
	assert_eq(str(bob_app.session.get("user", {}).get("id", "")), "pt-bob")
	assert_eq(_accept_request_count(fake), 1)

	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var setup_fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	var bridge := _bob_telegram_bridge(
		"/", ClientRouter.invite_start_param("invite-token-1", "A7F2")
	)
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob"
	auth.launch_invite_token_value = "invite-token-1"
	auth.launch_invite_public_id_value = "A7F2"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	var app2 := SymposionApp.new(bridge, setup_fake, auth)
	await app2.start()
	assert_eq(app2.screen_kind, "table")
	assert_eq(app2.table.get("table_id"), "tbl-1")
	assert_eq(_accept_request_count(setup_fake), 1)
	bridge.replace_path("/")
	bridge.path = "/"
	bridge.path_changed = true
	assert_eq(bridge.consume_path_change(), true)
	await app2.resolve_route()
	assert_eq(app2.screen_kind, "home")
	assert_eq(_accept_request_count(setup_fake), 1)


func test_telegram_launch_error_displays_public_id_not_token() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	var bridge := _bob_telegram_bridge("/", ClientRouter.invite_start_param("bad-token", "A7F2"))
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob"
	auth.launch_invite_token_value = "bad-token"
	auth.launch_invite_public_id_value = "A7F2"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(app.screen_kind, "join_error")
	assert_eq(app.screen_title, "A7F2")
	assert_not_contains(app.screen_title, "bad-token")


func test_invalid_telegram_launch_invite_is_ignored() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	var bridge := _bob_telegram_bridge("/", "not-a-join-payload")
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(app.screen_kind, "home")


func test_reconnect_loads_request_history_and_invitation() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "host_visible"))
	var bob_env := _bob_app(fake, "/")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.open_table("tbl-1")
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	await app.poll()
	await app.reveal_request()
	assert_eq(app.request.get("status"), "revealed")

	var reconnect_env := _bob_app(fake, "/tables/tbl-1")
	var reconnect: SymposionApp = reconnect_env.app
	await reconnect.start()
	assert_eq(reconnect.screen_kind, "table")
	assert_eq(reconnect.request.get("request_id"), "req-1")
	assert_eq(reconnect.request.get("status"), "revealed")
	assert_eq(reconnect.request.responses[0].content, {"name": "Bob", "class": "mage"})
	assert_eq(reconnect.requests.size(), 1)

	var host_reconnect_env := _fake_app_for(
		_shared_storage_bridge("/tables/tbl-1"), fake, "init-alice", "pt-alice", "Alice"
	)
	var host_reconnect: SymposionApp = host_reconnect_env.app
	await host_reconnect.start()
	assert_eq(host_reconnect.request.get("request_id"), "req-1")
	assert_eq(host_reconnect.invitation_token, "invite-token-1")


func test_stale_request_selection_and_poll_responses_are_discarded() -> void:
	var fake = FakeContract.new()
	var ids := _setup_table(fake)
	var table_id := str(ids.table_id)
	var host_token: String = fake.token_for("pt-alice")
	(
		fake
		. api(
			"POST",
			"/api/v3/tables/%s/requests" % table_id,
			host_token,
			_manual_payload(["pt-bob"], "host_visible"),
		)
	)
	(
		fake
		. api(
			"POST",
			"/api/v3/tables/%s/requests" % table_id,
			host_token,
			_manual_payload(["pt-bob"], "host_visible"),
		)
	)
	var bridge := _shared_storage_bridge("/tables/%s" % table_id)
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	var gated = GatedTransport.new()
	gated.inner = fake
	var app := SymposionApp.new(bridge, gated, auth)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.selected_request_id, "req-2")
	assert_eq(app.request.get("request_id"), "req-2")

	gated.gate_suffix = "/requests/req-1"
	gated.one_shot = true
	app.select_request("req-1")
	await wait_for(func() -> bool: return gated.paused, "stale request fetch paused")
	await app.select_request("req-2")
	assert_eq(app.selected_request_id, "req-2")
	assert_eq(app.request.get("request_id"), "req-2")
	gated.release()
	await tree.process_frame
	await tree.process_frame
	assert_eq(app.selected_request_id, "req-2")
	assert_eq(app.request.get("request_id"), "req-2")


func test_unauthorized_clears_session_and_returns_to_auth() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()
	await app.create_table()
	assert_eq(app.screen_kind, "table")
	fake.forced_failure_suffix = "/api/v3/tables/tbl-1"
	fake.forced_failure = ContractResult.failure(401, "unauthenticated", "expired")
	await app.poll()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_SESSION_EXPIRED)
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_true(app.table.is_empty())
	fake.forced_failure = null
	await app.retry_auth()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(str(app.session.get("user", {}).get("id", "")), "pt-alice")
	assert_ne(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_conflict_reasons_poll_errors_and_refresh() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "hidden_until_reveal"))
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	assert_eq(bob_app.notice, "")
	await app.close_request()
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	assert_contains(bob_app.notice, "no longer accepting")
	assert_eq(bob_app.request.get("status"), "closed")

	fake.forced_failure_suffix = "/tables/tbl-1"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.poll()
	assert_eq(app.poll_error, "temporarily down")
	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	await app.poll()
	assert_eq(app.poll_error, "")
	assert_eq(app.screen_kind, "table")


func test_request_action_guards_and_errors() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "hidden_until_reveal"))
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.close_request()
	assert_eq(bob_app.request.get("status"), "open")
	await bob_app.reveal_request()
	assert_eq(bob_app.request.get("status"), "open")
	await bob_app.cancel_request()
	assert_eq(bob_app.request.get("status"), "open")
	await bob_app.compose_manual_request(_manual_payload(["pt-bob"]))
	assert_true(bob_app.request.get("request_id") == "req-1")
	assert_eq(app.screen_kind, "table")
	await app.close_request()
	assert_eq(app.request.get("status"), "closed")
	assert_eq(app.screen_kind, "table")
	await app.cancel_request()
	assert_eq(app.request.get("status"), "cancelled")
	assert_eq(app.screen_kind, "table")


func test_member_leave_clears_context_only_after_success() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "host_visible"))
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	fake.forced_failure_suffix = "/members/pt-bob"
	fake.forced_failure = ContractResult.failure(409, "conflict", "closed", "table_closed")
	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("table_id"), "tbl-1")
	assert_eq(bob_app.notice, "This table is closed.")
	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	await app.close_table()
	await bob_app.poll()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)


func test_member_leave_and_host_close_table_flow() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "home")
	assert_true(bob_app.table.is_empty())
	var saw_delete := false
	for request_log: Dictionary in fake.requests:
		if str(request_log.get("url", "")).ends_with("/members/pt-bob"):
			saw_delete = true
			assert_eq(request_log.get("method"), "DELETE")
			assert_eq(
				request_log.get("url"),
				"https://server.test/api/v3/tables/tbl-1/members/pt-bob",
			)
	assert_true(saw_delete)

	await app.leave_table()
	assert_eq(app.screen_kind, "table")
	await app.close_table()
	assert_eq(app.screen_kind, "home")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(app.bridge.path, "/")
	assert_true(app.table.is_empty())
	assert_true(app.request.is_empty())
	assert_true(app.requests.is_empty())
	assert_true(app.bundled_profiles.is_empty())
	assert_true(app.my_tables.is_empty())


func test_remote_table_closure_and_direct_closed_route_return_home() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "hidden_until_reveal"))
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await app.close_table()
	assert_eq(app.screen_kind, "home")
	await bob_app.poll()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(bob_app.table.is_empty())
	assert_true(bob_app.request.is_empty())
	assert_eq(bob_app.bridge.path, "/")
	assert_true(bob_app.my_tables.is_empty())

	var direct_env := _bob_app(fake, "/tables/tbl-1")
	var direct: SymposionApp = direct_env.app
	await direct.start()
	assert_eq(direct.screen_kind, "home")
	assert_eq(direct.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(direct.table.is_empty())


func test_inflight_poll_cannot_restore_closed_table() -> void:
	var fake = FakeContract.new()
	var ids := _setup_table(fake)
	var table_id := str(ids.table_id)
	var bridge := _shared_storage_bridge("/tables/%s" % table_id)
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	var gated = GatedTransport.new()
	gated.inner = fake
	var app := SymposionApp.new(bridge, gated, auth)
	await app.start()
	assert_eq(app.screen_kind, "table")
	gated.gate_suffix = "/tables/%s" % table_id
	gated.one_shot = true
	app.poll()
	await wait_for(func() -> bool: return gated.paused, "poll paused")
	fake.api("POST", "/api/v3/tables/%s/close" % table_id, fake.token_for("pt-alice"))
	gated.release()
	await wait_for(func() -> bool: return app.screen_kind == "home", "home after closure")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(app.table.is_empty())


func test_cancelling_request_keeps_users_on_open_table() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	await app.compose_manual_request(_manual_payload(["pt-bob"], "hidden_until_reveal"))
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await app.cancel_request()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.request.get("status"), "cancelled")
	await bob_app.poll()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("status"), "open")
	assert_eq(bob_app.request.get("status"), "cancelled")


func test_home_lists_server_tables_and_navigates_without_invite() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_true(app.my_tables.is_empty())
	await app.create_table()
	await app.navigate_home()
	assert_eq(app.my_tables.size(), 1)
	assert_eq(app.my_tables[0].get("table_id"), "tbl-1")
	assert_eq(app.my_tables[0].get("name"), "Table")
	assert_eq(app.my_tables[0].get("public_id"), "A7F2")
	await app.open_table("tbl-1")
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")


func test_home_table_list_loading_empty_error_retry_and_auth_states() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "")
	assert_true(app.my_tables.is_empty())
	var observed: Array = []
	fake.before_response = func(method: String, url: String) -> void:
		if method == "GET" and url.ends_with("/api/v3/tables"):
			observed.append({"loading": app.my_tables_loading, "error": app.my_tables_error})
	await app.refresh_my_tables()
	assert_eq(observed.size(), 1)
	assert_eq(observed[0].get("loading"), true)
	assert_eq(observed[0].get("error"), "")
	fake.before_response = Callable()
	fake.forced_failure_suffix = "/api/v3/tables"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.refresh_my_tables()
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "temporarily down")
	assert_true(app.my_tables.is_empty())
	assert_eq(app.screen_kind, "home")
	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	assert_true(fake.api("POST", "/api/v3/tables", fake.token_for("pt-alice")).ok)
	await app.refresh_my_tables()
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "")
	assert_eq(app.my_tables.size(), 1)

	var auth_env := _make_app()
	var auth_app: SymposionApp = auth_env.app
	var auth_fake = auth_env.fake
	await auth_app.start()
	auth_fake.forced_failure_suffix = "/api/v3/tables"
	auth_fake.forced_failure = ContractResult.failure(401, "unauthenticated", "expired")
	await auth_app.refresh_my_tables()
	assert_eq(auth_app.screen_kind, "auth")
	assert_true(auth_app.session.is_empty())
	assert_true(auth_app.my_tables.is_empty())
	assert_false(auth_app.my_tables_loading)
	assert_eq(auth_app.my_tables_error, "")


func test_home_list_refreshes_after_leave_and_close() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	var bob_env := _bob_app(fake, "/")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.my_tables.size(), 1)
	await bob_app.open_table("tbl-1")
	assert_eq(bob_app.screen_kind, "table")
	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "home")
	assert_true(bob_app.my_tables.is_empty())
	assert_eq(fake.requests[-1].method, "GET")
	assert_eq(fake.requests[-1].url, "https://server.test/api/v3/tables")

	var host_env := _make_app()
	var host_app: SymposionApp = host_env.app
	var host_fake = host_env.fake
	await host_app.start()
	await host_app.create_table()
	await host_app.navigate_home()
	assert_eq(host_app.my_tables.size(), 1)
	await host_app.open_table("tbl-1")
	await host_app.close_table()
	assert_eq(host_app.screen_kind, "home")
	assert_eq(host_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(host_app.table.is_empty())
	assert_true(host_app.my_tables.is_empty())
	var saw_close := false
	var saw_refresh_after_close := false
	for request: Dictionary in host_fake.requests:
		var url := str(request.get("url", ""))
		if url.ends_with("/api/v3/tables/tbl-1/close"):
			saw_close = true
		elif (
			saw_close
			and str(request.get("method", "")) == "GET"
			and url.ends_with("/api/v3/tables")
		):
			saw_refresh_after_close = true
	assert_true(saw_close)
	assert_true(saw_refresh_after_close)


func _shared_storage_bridge(path: String = "/") -> BrowserBridge:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.path = path
	bridge.set_config({"serverUrl": "https://server.test"})
	return bridge


func _fake_app_for(
	bridge: BrowserBridge, fake: Object, init_data: String, user_id: String, display_name: String
) -> Dictionary:
	var auth = FakeAuth.new()
	auth.init_data_value = init_data
	auth.result = FakeAuth.session_for(user_id, display_name)
	var app := SymposionApp.new(bridge, fake, auth)
	return {"app": app, "auth": auth}


func test_cross_account_session_reuse_is_prevented_with_shared_storage() -> void:
	var fake = FakeContract.new()
	var bridge := _shared_storage_bridge()
	var alice_env := _fake_app_for(bridge, fake, "init-alice", "pt-alice", "Alice")
	var alice_app: SymposionApp = alice_env.app
	await alice_app.start()
	await alice_app.create_table()
	assert_eq(alice_app.screen_kind, "table")
	assert_contains(bridge.storage_get(SessionStore.STORAGE_KEY), "pt-alice")
	bridge.init_data = "init-bob"
	var bob_env := _fake_app_for(bridge, fake, "init-bob", "pt-bob", "Bob")
	var bob_app: SymposionApp = bob_env.app
	var bob_auth = bob_env.auth
	var request_start: int = fake.requests.size()
	await bob_app.start()
	assert_eq(bob_auth.authenticate_calls, ["init-bob"])
	assert_eq(str(bob_app.session.get("access_token", "")), "token-pt-bob")
	assert_eq(str(bob_app.session.get("user", {}).get("id", "")), "pt-bob")
	assert_eq(bob_app.screen_kind, "fatal")
	assert_eq(bob_app.screen_title, "Cannot load table")
	assert_true(bob_app.table.is_empty())
	assert_contains(bridge.storage_get(SessionStore.STORAGE_KEY), "pt-bob")
	for index in range(request_start, fake.requests.size()):
		var request: Dictionary = fake.requests[index]
		if str(request.get("url", "")).contains("/api/v3/tables"):
			assert_eq(str(request.get("token", "")), "token-pt-bob")
	bridge.init_data = "init-alice"
	var alice_again_env := _fake_app_for(bridge, fake, "init-alice", "pt-alice", "Alice")
	var alice_again: SymposionApp = alice_again_env.app
	var alice_again_auth = alice_again_env.auth
	await alice_again.start()
	assert_eq(alice_again_auth.authenticate_calls, ["init-alice"])
	assert_eq(str(alice_again.session.get("access_token", "")), "token-pt-alice")
	assert_eq(alice_again.screen_kind, "table")
	assert_eq(str(alice_again.table.get("table_id", "")), "tbl-1")
	assert_contains(bridge.storage_get(SessionStore.STORAGE_KEY), "pt-alice")


func test_expired_init_data_discards_cached_session_without_reuse() -> void:
	var fake = FakeContract.new()
	var bridge := _shared_storage_bridge("/tables/tbl-1")
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = "init-expired"
	auth.result = ContractResult.failure(401, "unauthorized", "Invalid Telegram init data.")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(auth.authenticate_calls, ["init-expired"])
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TELEGRAM_CREDENTIAL_INVALID)
	assert_contains(app.screen_message, "reopen")
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_true(app.table.is_empty())
	assert_true(app.request.is_empty())
	assert_eq(fake.requests.size(), 1)
	assert_eq(fake.requests[0].url, "https://server.test/api/v3/protocol")
	for request: Dictionary in fake.requests:
		assert_false(str(request.get("token", "")).contains("alice"))


func test_missing_init_data_inside_telegram_fails_closed() -> void:
	var fake = FakeContract.new()
	var bridge := _shared_storage_bridge("/tables/tbl-1")
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = ""
	auth.embedded = true
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_true(auth.authenticate_calls.is_empty())
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TELEGRAM_CREDENTIAL_MISSING)
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_true(app.table.is_empty())
	for request: Dictionary in fake.requests:
		assert_false(str(request.get("token", "")).contains("alice"))


func test_same_account_telegram_launch_verifies_and_preserves_invite() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	var bridge := _bob_telegram_bridge(
		"/", ClientRouter.invite_start_param("invite-token-1", "A7F2")
	)
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-bob", "Bob").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob"
	auth.launch_invite_token_value = "invite-token-1"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(auth.authenticate_calls, ["init-bob"])
	assert_eq(str(app.session.get("user", {}).get("id", "")), "pt-bob")
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(_accept_request_count(fake), 1)
	assert_contains(bridge.storage_get(SessionStore.STORAGE_KEY), "pt-bob")


func test_unauthorized_reauthentication_recovers_current_route() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()
	await app.create_table()
	assert_eq(app.screen_kind, "table")
	fake.forced_failure_suffix = "/api/v3/tables/tbl-1"
	fake.forced_failure = ContractResult.failure(401, "unauthenticated", "expired")
	await app.poll()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_SESSION_EXPIRED)
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_true(app.table.is_empty())
	fake.forced_failure = null
	await app.retry_auth()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(str(app.session.get("user", {}).get("id", "")), "pt-alice")
	assert_ne(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_pending_telegram_invite_survives_failed_auth_and_reset() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	var bridge := _bob_telegram_bridge(
		"/", ClientRouter.invite_start_param("invite-token-1", "A7F2")
	)
	var auth = FakeAuth.new()
	auth.init_data_value = "init-bob-expired"
	auth.launch_invite_token_value = "invite-token-1"
	auth.result = ContractResult.failure(401, "unauthorized", "Invalid Telegram init data.")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_true(app.session.is_empty())
	assert_eq(app.screen_kind, "auth")
	assert_eq(_accept_request_count(fake), 0)
	auth.init_data_value = "init-bob-fresh"
	auth.result = FakeAuth.session_for("pt-bob", "Bob")
	await app.reset_session()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(_accept_request_count(fake), 1)
	assert_eq(auth.authenticate_calls, ["init-bob-expired", "init-bob-fresh"])


func test_reset_session_clears_account_state_and_reauthenticates() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var auth = env.auth
	await app.start()
	await app.create_table()
	await app.create_invitation()
	assert_eq(app.screen_kind, "table")
	assert_ne(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	await app.reset_session()
	assert_eq(auth.authenticate_calls, ["init-alice", "init-alice"])
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(bridge.path, "/tables/tbl-1")
	auth.result = ContractResult.failure(401, "unauthorized", "Invalid Telegram init data.")
	await app.reset_session()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TELEGRAM_CREDENTIAL_INVALID)
	assert_true(app.session.is_empty())
	assert_true(app.table.is_empty())
	assert_true(app.request.is_empty())
	assert_eq(app.invitation_token, "")
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_false(app.busy)


func test_reset_session_clears_state_and_ignores_inflight_poll() -> void:
	var fake = FakeContract.new()
	var ids := _setup_table(fake)
	var table_id := str(ids.table_id)
	var bridge := _shared_storage_bridge("/tables/%s" % table_id)
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = ""
	var gated = GatedTransport.new()
	gated.inner = fake
	var app := SymposionApp.new(bridge, gated, auth)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("status"), "open")
	gated.gate_suffix = "/api/v3/tables/%s" % table_id
	gated.one_shot = true
	app.poll()
	await wait_for(func() -> bool: return gated.paused, "poll paused")
	auth.embedded = true
	auth.init_data_value = ""
	await app.reset_session()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TELEGRAM_CREDENTIAL_MISSING)
	assert_true(app.session.is_empty())
	assert_true(app.table.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	gated.release()
	await tree.process_frame
	await tree.process_frame
	assert_eq(app.screen_kind, "auth")
	assert_true(app.table.is_empty())
	assert_true(app.session.is_empty())
	assert_eq(app.poll_error, "")
