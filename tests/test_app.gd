extends "res://tests/test_case.gd"

const FakeBridge = preload("res://tests/helpers/fake_bridge.gd")
const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const FakeAuth = preload("res://tests/helpers/fake_auth.gd")
const GatedTransport = preload("res://tests/helpers/gated_transport.gd")


func _make_app(
	wire_version: int = 1,
	contract_version: String = "1.1.0",
	game_types: Array = ["rock_paper_scissors"],
	init_data: String = "init-alice",
	auth_result: ContractResult = null
) -> Dictionary:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.set_config({"serverUrl": "https://server.test"})
	var fake = FakeContract.new()
	fake.wire_version = wire_version
	fake.contract_version = contract_version
	fake.game_types = game_types.duplicate()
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
		if str(request.get("url", "")).ends_with("/v1/invitations/accept"):
			count += 1
	return count


func _setup_game(
	fake: Object, players: Array = ["pt-alice", "pt-bob"], observers: Array = []
) -> Dictionary:
	var owner_token: String = fake.token_for("pt-alice")
	var table_result: ContractResult = fake.api("POST", "/v1/tables", owner_token)
	var table_id := str(table_result.data.get("table_id", ""))
	var invitation_result: ContractResult = fake.api(
		"POST", "/v1/tables/%s/invitations" % table_id, owner_token
	)
	var token := str(invitation_result.data.get("token", ""))
	for user_id: Variant in players + observers:
		var actor := str(user_id)
		if actor == "pt-alice":
			continue
		(
			fake
			. api(
				"POST",
				"/v1/invitations/accept",
				fake.token_for(actor),
				{"token": token},
			)
		)
	var game_result: ContractResult = (
		fake
		. api(
			"POST",
			"/v1/tables/%s/games" % table_id,
			owner_token,
			{"game_type": "rock_paper_scissors"},
		)
	)
	var game_id := str(game_result.data.get("game_id", ""))
	for user_id: Variant in players:
		(
			fake
			. api(
				"POST",
				"/v1/tables/%s/games/%s/players" % [table_id, game_id],
				fake.token_for(str(user_id)),
			)
		)
	return {"table_id": table_id, "game_id": game_id, "token": token}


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
	assert_eq(fake.requests[0].url, "https://server.test/v1/protocol")
	assert_eq(fake.requests[0].token, "")


func test_prompts_auth_without_session_or_init_data() -> void:
	var env := _make_app(1, "1.1.0", ["rock_paper_scissors"], "")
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
		1,
		"1.1.0",
		["rock_paper_scissors"],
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


func test_rejects_incompatible_protocol_and_missing_rps() -> void:
	var incompatible_env := _make_app()
	var incompatible_app: SymposionApp = incompatible_env.app
	var incompatible_fake = incompatible_env.fake
	incompatible_fake.wire_version = 2
	await incompatible_app.start()
	assert_eq(incompatible_app.screen_kind, "fatal")
	assert_eq(incompatible_app.screen_title, "Incompatible server protocol")
	assert_eq(incompatible_fake.requests.size(), 1)
	assert_eq(incompatible_fake.requests[0].url, "https://server.test/v1/protocol")

	var missing_env := _make_app(1, "1.1.0", ["chess"])
	var missing_app: SymposionApp = missing_env.app
	await missing_app.start()
	assert_eq(missing_app.screen_kind, "fatal")
	assert_eq(missing_app.screen_title, "Unsupported server")
	assert_contains(missing_app.screen_message, "rock_paper_scissors")


func test_empty_server_url_uses_page_origin() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://same-origin.test"
	bridge.set_config({})
	var fake = FakeContract.new()
	var auth = FakeAuth.new()
	auth.init_data_value = "init-alice"
	auth.result = FakeAuth.session_for("pt-alice", "Alice")
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(fake.requests[0].url, "https://same-origin.test/v1/protocol")
	assert_eq(app.screen_kind, "home")


func test_configuration_error_is_fatal_without_requests() -> void:
	var env := _make_app()
	var bridge: BrowserBridge = env.bridge
	var app: SymposionApp = env.app
	var fake = env.fake
	var auth = env.auth
	bridge.set_config({"serverUrl": 42})
	app = SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(app.screen_kind, "fatal")
	assert_eq(app.screen_title, "Configuration error")
	assert_true(fake.requests.is_empty())
	assert_eq(auth.activate_calls, 0)


func test_create_table_invite_three_players_reveal_and_repeat() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()

	await app.create_table()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(app.table.get("name"), "Table")
	assert_eq(app.table.get("public_id"), "A7F2")
	assert_eq(bridge.path, "/tables/tbl-1")
	assert_eq(bridge.push_paths, ["/tables/tbl-1"])
	assert_true(app.invitation_token.is_empty())
	assert_eq(app.invite_url(), "")

	await app.create_invitation()
	assert_eq(app.invitation_token, "invite-token-1")
	assert_eq(app.invite_url(), "https://client.test/join/A7F2/invite-token-1")
	assert_eq(fake.requests[-1].body, null)

	await app.create_game("rock_paper_scissors")
	assert_eq(app.game.get("game_id"), "game-1")
	assert_eq(app.game.get("status"), "open")
	assert_eq(app.game.get("you").get("role"), "observer")
	assert_eq(app.table.get("current_game_id"), "game-1")
	assert_true(app.self_player().is_empty())

	await app.join_game()
	assert_eq(app.game.get("you").get("role"), "player")
	assert_eq(app.game.get("players").size(), 1)

	for user_id: String in ["pt-bob", "pt-carol", "pt-dave"]:
		var accepted: ContractResult = (
			fake
			. api(
				"POST",
				"/v1/invitations/accept",
				fake.token_for(user_id),
				{"token": "invite-token-1"},
			)
		)
		assert_true(accepted.ok)
	for user_id: String in ["pt-bob", "pt-carol"]:
		var joined: ContractResult = (
			fake
			. api(
				"POST",
				"/v1/tables/tbl-1/games/game-1/players",
				fake.token_for(user_id),
			)
		)
		assert_true(joined.ok)

	await app.poll()
	assert_eq(app.table.get("members").size(), 4)
	assert_eq(app.game.get("players").size(), 3)
	assert_eq(app.game.get("status"), "open")

	await app.start_game()
	assert_eq(app.game.get("status"), "active")
	assert_eq(app.game.get("players").size(), 3)
	assert_false(app.game.has("result"))

	await app.choose("paper")
	assert_eq(app.game.get("status"), "active")
	assert_eq(app.self_player().get("choice"), "paper")
	assert_eq(app.game.get("players")[1].get("choice"), null)
	assert_eq(app.game.get("players")[2].get("choice"), null)

	await app.reveal_game()
	assert_eq(app.game.get("status"), "active")
	assert_eq(
		app.notice,
		"Every player must submit a choice before the organiser can reveal them.",
	)

	for entry: Array in [["pt-bob", "rock"], ["pt-carol", "scissors"]]:
		var submitted: ContractResult = (
			fake
			. api(
				"POST",
				"/v1/tables/tbl-1/games/game-1/actions",
				fake.token_for(str(entry[0])),
				{
					"game_type": "rock_paper_scissors",
					"action": "choose",
					"choice": str(entry[1]),
				},
			)
		)
		assert_true(submitted.ok)
		assert_eq(submitted.data.get("status"), "active")

	await app.poll()
	assert_eq(app.game.get("status"), "active")
	for player: Dictionary in app.game.get("players"):
		assert_eq(player.get("submitted"), true)
	assert_eq(app.game.get("players")[0].get("choice"), "paper")
	assert_eq(app.game.get("players")[1].get("choice"), null)
	assert_eq(app.game.get("players")[2].get("choice"), null)

	await app.reveal_game()
	assert_eq(app.game.get("status"), "completed")
	assert_eq(app.game.get("players")[0].get("choice"), "paper")
	assert_eq(app.game.get("players")[1].get("choice"), "rock")
	assert_eq(app.game.get("players")[2].get("choice"), "scissors")
	assert_false(app.game.has("result"))
	assert_eq(app.notice, "")

	await app.create_game("rock_paper_scissors")
	assert_eq(app.game.get("game_id"), "game-2")
	assert_eq(app.game.get("status"), "open")
	assert_eq(app.table.get("current_game_id"), "game-2")
	assert_eq(fake.game_count(), 2)
	assert_eq(bridge.path, "/tables/tbl-1")


func test_organizer_renames_table_and_members_see_it_on_refresh() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()

	var bob_env := _bob_app(fake, "/join/A7F2/invite-token-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(app.table.get("name"), "Table")
	assert_eq(app.table.get("public_id"), "A7F2")
	assert_eq(bob_app.table.get("name"), "Table")

	await app.rename_table("Friday Games")
	assert_eq(app.table.get("name"), "Friday Games")
	assert_eq(app.table.get("public_id"), "A7F2")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables/tbl-1/rename")
	assert_eq(fake.requests[-1].body, {"name": "Friday Games"})
	assert_eq(app.invite_url(), "https://client.test/join/A7F2/invite-token-1")

	await bob_app.poll()
	assert_eq(bob_app.table.get("name"), "Friday Games")
	assert_eq(bob_app.table.get("public_id"), "A7F2")

	await app.rename_table(" Friday Games")
	assert_eq(app.table.get("name"), "Friday Games")
	assert_ne(app.notice, "")

	var request_count: int = fake.requests.size()
	await bob_app.rename_table("Hacked")
	assert_eq(fake.requests.size(), request_count)
	assert_eq(bob_app.table.get("name"), "Friday Games")

	fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice"))
	await app.poll()
	assert_eq(app.screen_kind, "home")
	assert_eq(app.bridge.path, "/")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_eq(app.invitation_token, "")
	request_count = fake.requests.size()
	await app.rename_table("Closed rename")
	assert_eq(fake.requests.size(), request_count)
	assert_true(app.table.is_empty())


func test_join_via_link_and_home_form() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()

	var bob_env := _bob_app(fake, "/join/A7F2/invite-token-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("table_id"), "tbl-1")
	assert_eq(bob_bridge.path, "/tables/tbl-1")
	assert_eq(bob_bridge.replace_paths, ["/tables/tbl-1"])
	assert_true(bob_app.invitation_token.is_empty())
	assert_eq(bob_app.table.get("members").size(), 2)

	var legacy_env := _bob_app(fake, "/join/invite-token-1")
	var legacy_app: SymposionApp = legacy_env.app
	await legacy_app.start()
	assert_eq(legacy_app.screen_kind, "table")
	assert_eq(legacy_app.table.get("table_id"), "tbl-1")

	var form_env := _bob_app(fake, "/")
	# Bob is already a member, and accepting again is idempotent.
	var form_app: SymposionApp = form_env.app
	var form_bridge: BrowserBridge = form_env.bridge
	await form_app.start()
	assert_eq(form_app.screen_kind, "home")
	await form_app.enter_invite_code("not a valid link")
	assert_eq(form_app.screen_kind, "home")
	assert_eq(form_app.screen_message, "Enter a valid invite link or code.")
	assert_eq(form_app.invite_value, "not a valid link")
	await form_app.enter_invite_code("https://client.test/join/invite-token-1")
	assert_eq(form_app.screen_kind, "table")
	assert_eq(form_bridge.path, "/tables/tbl-1")
	assert_true(form_bridge.push_paths.has("/join/invite-token-1"))
	await form_app.navigate_home()
	await form_app.enter_invite_code("https://client.test/join/A7F2/invite-token-1")
	assert_eq(form_app.screen_kind, "table")
	assert_eq(form_bridge.path, "/tables/tbl-1")
	assert_true(form_bridge.push_paths.has("/join/A7F2/invite-token-1"))


func test_telegram_launch_invite_joins_cold_start_once() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()

	var bridge := _bob_telegram_bridge(
		"/", ClientRouter.invite_start_param("invite-token-1", "A7F2")
	)
	var app := SymposionApp.new(bridge, fake)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(bridge.path, "/tables/tbl-1")
	assert_ne(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	var accepted_once := _accept_request_count(fake)
	assert_eq(accepted_once, 1)

	await app.navigate_home()
	assert_eq(app.screen_kind, "home")
	assert_eq(bridge.path, "/")
	await app.resolve_route()
	assert_eq(app.screen_kind, "home")
	assert_eq(_accept_request_count(fake), accepted_once)


func test_telegram_launch_invite_uses_existing_session() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()

	var bridge := _bob_telegram_bridge("/", ClientRouter.invite_start_param("invite-token-1"))
	bridge.init_data = ""
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-bob", "Bob").data
	)
	var app := SymposionApp.new(bridge, fake)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), "tbl-1")
	assert_eq(_accept_request_count(fake), 1)
	for request: Dictionary in fake.requests:
		assert_false(
			str(request.get("url", "")).ends_with("/api/v1/auth/telegram"),
			"existing session must not authenticate again",
		)


func test_invalid_telegram_launch_invite_is_ignored() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()

	var bridge := _bob_telegram_bridge("/", "join_not-valid!")
	var app := SymposionApp.new(bridge, fake)
	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_eq(bridge.path, "/")
	assert_eq(_accept_request_count(fake), 0)


func test_telegram_launch_error_displays_public_id_not_token() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	var bridge := _bob_telegram_bridge(
		"/", ClientRouter.invite_start_param("missing-token", "A7F2")
	)
	var bob_app := SymposionApp.new(bridge, fake)
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "join_error")
	assert_eq(bob_app.screen_title, "A7F2")
	assert_false(bob_app.screen_message.contains("missing-token"))


func test_join_error_and_navigation_home() -> void:
	var setup_env := _make_app()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()

	var bob_env := _bob_app(fake, "/join/missing")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "join_error")
	assert_eq(bob_app.screen_title, "missing")
	assert_eq(bob_app.screen_message, "No matching resource was found.")
	await bob_app.navigate_home()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_bridge.path, "/")


func test_reconnect_loads_completed_history_and_invitation() -> void:
	var env := _make_app()
	var fake = env.fake
	var ids := _setup_game(fake, ["pt-alice", "pt-bob", "pt-carol"], ["pt-dave"])
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/start", fake.token_for("pt-alice"))
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-alice"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "paper"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-bob"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "rock"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-carol"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "scissors"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/reveal",
			fake.token_for("pt-alice"),
		)
	)
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.path = "/tables/%s" % ids.table_id
	bridge.set_config({"serverUrl": "https://server.test"})
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = ""
	var app := SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.game.get("status"), "completed")
	assert_eq(app.game.get("players")[0].get("choice"), "paper")
	assert_eq(app.game.get("players")[1].get("choice"), "rock")
	assert_eq(app.game.get("players")[2].get("choice"), "scissors")
	assert_true(app.game.has("result") == false)
	assert_eq(app.invitation_token, "invite-token-1")


func test_unauthorized_clears_session_and_returns_to_auth() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()
	await app.create_table()
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	bridge.path = "/tables/tbl-1"
	fake.forced_failure_suffix = "/v1/tables/tbl-1"
	fake.forced_failure = ContractResult.failure(401, "unauthenticated", "expired")
	await app.start()
	assert_eq(app.screen_kind, "auth")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_SESSION_EXPIRED)
	assert_true(app.session.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_conflict_reasons_poll_errors_and_refresh() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	var ids := _setup_game(fake, ["pt-alice", "pt-bob"])
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/start", fake.token_for("pt-alice"))
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-alice"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "rock"},
		)
	)
	bridge.path = "/tables/tbl-1"
	bridge.storage[SessionStore.STORAGE_KEY] = JSON.stringify(
		FakeAuth.session_for("pt-alice", "Alice").data
	)
	var auth = FakeAuth.new()
	auth.init_data_value = ""
	app = SymposionApp.new(bridge, fake, auth)
	await app.start()
	assert_eq(app.game.get("status"), "active")
	assert_eq(app.self_player().get("choice"), "rock")

	await app.choose("scissors")
	assert_eq(app.notice, "Your choice is already locked in.")
	assert_eq(app.game.get("status"), "active")
	assert_eq(app.self_player().get("choice"), "rock")

	fake.forced_failure_suffix = "/v1/tables/tbl-1"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.poll()
	assert_eq(app.poll_error, "temporarily down")
	fake.forced_failure = null
	await app.poll()
	assert_eq(app.poll_error, "")

	fake.forced_failure_suffix = "/v1/tables/tbl-1/games"
	fake.forced_failure = ContractResult.failure(
		409, "conflict", "A game is already open or active at this table.", "game_in_progress"
	)
	await app.create_game("rock_paper_scissors")
	assert_eq(app.notice, "A game is already in progress at this table.")
	fake.forced_failure = null
	assert_eq(ids.table_id, "tbl-1")


func test_start_and_repeat_guards_and_supported_games() -> void:
	var env := _make_app(1, "1.1.0", ["rock_paper_scissors", "future_game"])
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	assert_eq(app.supported_game_types(), ["rock_paper_scissors"])
	await app.create_table()
	await app.create_game("rock_paper_scissors")
	await app.join_game()
	await app.start_game()
	assert_eq(app.game.get("status"), "open")
	assert_eq(
		app.notice,
		"At least two players are needed before the game can start.",
	)
	await app.create_game("rock_paper_scissors")
	assert_eq(app.notice, "A game is already in progress at this table.")
	assert_eq(fake.game_count(), 1)


func test_member_leave_clears_context_only_after_success() -> void:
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
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)

	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("table_id"), "tbl-1")

	await bob_app.navigate_home()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_bridge.path, "/")
	for request: Dictionary in fake.requests:
		assert_ne(str(request.get("method", "")), "DELETE")
	assert_eq(fake.api("GET", "/v1/tables/tbl-1", fake.token_for("pt-bob")).status, 200)
	bob_bridge.path = "/tables/tbl-1"
	await bob_app.resolve_route()
	assert_eq(bob_app.screen_kind, "table")

	var requests_before_leave: int = fake.requests.size()
	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_bridge.path, "/")
	assert_true(bob_app.table.is_empty())
	assert_true(bob_app.game.is_empty())
	assert_eq(bob_app.invitation_token, "")
	assert_eq(bob_app.notice, "")
	assert_eq(bob_app.poll_error, "")
	assert_eq(fake.requests[requests_before_leave].method, "DELETE")
	assert_eq(
		fake.requests[requests_before_leave].url,
		"https://server.test/v1/tables/tbl-1/members/pt-bob",
	)
	assert_eq(fake.requests[requests_before_leave].token, "token-pt-bob")
	assert_null(fake.requests[requests_before_leave].body)
	assert_eq(fake.requests[-1].method, "GET")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables")
	assert_eq(fake.requests[-1].token, "token-pt-bob")
	assert_true(bob_app.my_tables.is_empty())
	var former_member: ContractResult = fake.api(
		"GET", "/v1/tables/tbl-1", fake.token_for("pt-bob")
	)
	assert_false(former_member.ok)
	assert_eq(former_member.code, "not_a_member")


func test_member_leave_failure_keeps_table_context() -> void:
	var env := _make_app()
	var fake = env.fake
	_setup_game(fake, ["pt-alice", "pt-bob"])
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/start", fake.token_for("pt-alice"))

	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.game.get("status"), "active")

	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_bridge.path, "/tables/tbl-1")
	assert_eq(str(bob_app.table.get("table_id", "")), "tbl-1")
	assert_eq(bob_app.table.get("members").size(), 2)
	assert_eq(bob_app.game.get("status"), "active")
	assert_eq(bob_app.notice, "A player in an active game cannot leave the table.")
	var saw_delete := false
	for request: Dictionary in fake.requests:
		if str(request.get("method", "")) == "DELETE":
			saw_delete = true
			assert_eq(
				str(request.get("url", "")),
				"https://server.test/v1/tables/tbl-1/members/pt-bob",
			)
	assert_true(saw_delete)


func test_organizer_cannot_leave_and_closes_table_with_contract_refresh() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	await app.create_game("rock_paper_scissors")
	await app.join_game()
	(
		fake
		. api(
			"POST",
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/players",
			fake.token_for("pt-bob"),
		)
	)
	await app.poll()
	await app.start_game()
	assert_eq(app.game.get("status"), "active")

	var before_leave: int = fake.requests.size()
	await app.leave_table()
	assert_eq(fake.requests.size(), before_leave)
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("organizer_id"), "pt-alice")
	assert_eq(app.game.get("status"), "active")

	await app.close_table()
	assert_eq(app.screen_kind, "home")
	assert_eq(app.bridge.path, "/")
	assert_true(app.bridge.replace_paths.has("/"))
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_eq(app.invitation_token, "")
	assert_eq(app.notice, "")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(app.my_tables.is_empty())
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "")
	var saw_close := false
	for request: Dictionary in fake.requests:
		var url := str(request.get("url", ""))
		if url.ends_with("/v1/tables/tbl-1/close"):
			saw_close = true
			assert_eq(str(request.get("method", "")), "POST")
			assert_eq(str(request.get("token", "")), "token-pt-alice")
		assert_false(url.ends_with("/cancel"), "close must not cancel games directly")
	assert_true(saw_close)
	var revoked_invite: ContractResult = (
		fake
		. api(
			"POST",
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	assert_false(revoked_invite.ok)
	assert_eq(revoked_invite.status, 409)
	assert_eq(revoked_invite.reason, "table_closed")
	assert_true(fake.api("GET", "/v1/tables/tbl-1", fake.token_for("pt-bob")).ok)


func test_non_organizer_close_is_not_sent_and_errors_keep_table() -> void:
	var env := _make_app()
	var fake = env.fake
	_setup_game(fake, ["pt-alice", "pt-bob"])
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	var before: int = fake.requests.size()
	await bob_app.close_table()
	assert_eq(fake.requests.size(), before)
	assert_eq(bob_app.table.get("status"), "open")
	assert_eq(bob_app.screen_kind, "table")

	var organizer_env := _make_app()
	var organizer_app: SymposionApp = organizer_env.app
	var organizer_fake = organizer_env.fake
	await organizer_app.start()
	await organizer_app.create_table()
	organizer_fake.forced_failure_suffix = "/v1/tables/tbl-1/close"
	organizer_fake.forced_failure = ContractResult.failure(
		500, "internal_error", "temporarily down"
	)
	await organizer_app.close_table()
	assert_eq(organizer_app.table.get("status"), "open")
	assert_eq(organizer_app.screen_kind, "table")
	assert_eq(organizer_app.notice, "temporarily down")


func test_remote_table_closure_returns_participant_to_my_tables() -> void:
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
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await setup_app.create_game("rock_paper_scissors")

	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	var request_index: int = fake.requests.size()
	assert_true(fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice")).ok)

	await bob_app.poll()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_bridge.path, "/")
	assert_true(bob_bridge.replace_paths.has("/"))
	assert_true(bob_app.table.is_empty())
	assert_true(bob_app.game.is_empty())
	assert_eq(bob_app.invitation_token, "")
	assert_eq(bob_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(bob_app.notice, "")
	assert_eq(bob_app.poll_error, "")
	assert_false(bob_app.busy)
	assert_false(bob_app.my_tables_loading)
	assert_eq(bob_app.my_tables_error, "")
	assert_true(bob_app.my_tables.is_empty())
	var saw_table_refresh := false
	for index: int in range(request_index, fake.requests.size()):
		var request: Dictionary = fake.requests[index]
		if (
			str(request.get("method", "")) == "GET"
			and str(request.get("url", "")) == "https://server.test/v1/tables"
		):
			saw_table_refresh = true
			assert_eq(str(request.get("token", "")), "token-pt-bob")
	assert_true(saw_table_refresh)
	await bob_app.poll()
	assert_eq(bob_app.screen_kind, "home")
	assert_true(bob_app.table.is_empty())


func test_member_action_after_remote_close_returns_home() -> void:
	var fake = FakeContract.new()
	_setup_game(fake, ["pt-alice", "pt-bob"])
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_true(fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice")).ok)

	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_bridge.path, "/")
	assert_true(bob_bridge.replace_paths.has("/"))
	assert_true(bob_app.table.is_empty())
	assert_true(bob_app.game.is_empty())
	assert_eq(bob_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(bob_app.notice, "")
	assert_false(bob_app.busy)
	assert_true(bob_app.my_tables.is_empty())


func test_direct_navigation_to_closed_table_returns_home() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	bridge.path = "/tables/tbl-1"
	assert_true(fake.api("POST", "/v1/tables", fake.token_for("pt-alice")).ok)
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games",
			fake.token_for("pt-alice"),
			{"game_type": "rock_paper_scissors"},
		)
	)
	assert_true(fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice")).ok)
	var request_index: int = fake.requests.size()

	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_eq(bridge.path, "/")
	assert_true(bridge.replace_paths.has("/"))
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_eq(app.invitation_token, "")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(app.notice, "")
	assert_true(app.my_tables.is_empty())
	assert_false(app.my_tables_loading)
	var saw_closed_table_read := false
	var saw_game_read := false
	for index: int in range(request_index, fake.requests.size()):
		var request: Dictionary = fake.requests[index]
		var url := str(request.get("url", ""))
		if url == "https://server.test/v1/tables/tbl-1":
			saw_closed_table_read = true
		if url.begins_with("https://server.test/v1/tables/tbl-1/games"):
			saw_game_read = true
	assert_true(saw_closed_table_read)
	assert_false(saw_game_read)


func test_cancelling_game_keeps_users_on_open_table() -> void:
	var fake = FakeContract.new()
	_setup_game(fake, ["pt-alice", "pt-bob"])
	var alice_bridge: BrowserBridge = _shared_storage_bridge("/tables/tbl-1")
	var alice_env := _fake_app_for(alice_bridge, fake, "init-alice", "pt-alice", "Alice")
	var alice_app: SymposionApp = alice_env.app
	var bob_env := _bob_app(fake, "/tables/tbl-1")
	var bob_app: SymposionApp = bob_env.app
	var bob_bridge: BrowserBridge = bob_env.bridge
	await alice_app.start()
	await bob_app.start()
	assert_eq(alice_app.screen_kind, "table")
	assert_eq(bob_app.screen_kind, "table")
	await alice_app.start_game()
	assert_eq(alice_app.game.get("status"), "active")
	await bob_app.poll()
	assert_eq(bob_app.game.get("status"), "active")

	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/cancel",
			fake.token_for("pt-alice"),
		)
	)
	await alice_app.poll()
	await bob_app.poll()
	for app: SymposionApp in [alice_app, bob_app]:
		assert_eq(app.screen_kind, "table")
		assert_eq(app.table.get("status"), "open")
		assert_eq(app.table.get("current_game_id"), null)
		assert_eq(app.game.get("status"), "cancelled")
		assert_eq(app.notice, "")
		assert_eq(app.poll_error, "")
		assert_eq(app.screen_message, "")
	assert_eq(alice_bridge.path, "/tables/tbl-1")
	assert_eq(bob_bridge.path, "/tables/tbl-1")
	assert_false(alice_bridge.replace_paths.has("/"))
	assert_false(bob_bridge.replace_paths.has("/"))


func test_inflight_poll_cannot_restore_closed_table_after_close() -> void:
	var fake = FakeContract.new()
	_setup_game(fake, ["pt-alice", "pt-bob"])
	var bridge := _shared_storage_bridge("/tables/tbl-1")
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

	gated.gate_suffix = "/v1/tables/tbl-1"
	gated.one_shot = true
	app.poll()
	await wait_for(func() -> bool: return gated.paused, "poll paused")
	await app.close_table()
	assert_eq(app.screen_kind, "home")
	assert_eq(bridge.path, "/")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(app.table.is_empty())
	assert_true(app.my_tables.is_empty())

	gated.release()
	await tree.process_frame
	await tree.process_frame
	assert_eq(app.screen_kind, "home")
	assert_eq(bridge.path, "/")
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(app.poll_error, "")
	assert_false(app.busy)
	await app.poll()
	assert_eq(app.screen_kind, "home")
	assert_true(app.table.is_empty())


func test_home_lists_server_tables_and_navigates_without_invite() -> void:
	var env := _make_app()
	var app: SymposionApp = env.app
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()
	assert_eq(app.screen_kind, "home")
	assert_true(app.my_tables.is_empty())
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables")
	assert_eq(fake.requests[-1].token, "token-pt-alice")

	var first: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	var second: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	var first_id := str(first.data.get("table_id", ""))
	var second_id := str(second.data.get("table_id", ""))
	await app.navigate_home()
	assert_eq(app.my_tables.size(), 2)
	assert_eq(app.my_tables[0].get("table_id"), first_id)
	assert_eq(app.my_tables[0].get("name"), "Table")
	assert_eq(app.my_tables[0].get("public_id"), "A7F2")
	assert_eq(app.my_tables[0].get("status"), "open")
	assert_eq(app.my_tables[1].get("table_id"), second_id)

	var accepts_before := _accept_request_count(fake)
	await app.open_table(second_id)
	assert_eq(app.screen_kind, "table")
	assert_eq(app.table.get("table_id"), second_id)
	assert_eq(bridge.path, "/tables/%s" % second_id)
	assert_eq(_accept_request_count(fake), accepts_before)

	assert_true(fake.api("POST", "/v1/tables/%s/close" % first_id, fake.token_for("pt-alice")).ok)
	await app.navigate_home()
	assert_eq(app.my_tables.size(), 1)
	assert_eq(app.my_tables[0].get("table_id"), second_id)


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
		if method == "GET" and url.ends_with("/v1/tables"):
			observed.append({"loading": app.my_tables_loading, "error": app.my_tables_error})
	await app.refresh_my_tables()
	assert_eq(observed.size(), 1)
	assert_eq(observed[0].get("loading"), true)
	assert_eq(observed[0].get("error"), "")
	fake.before_response = Callable()

	fake.forced_failure_suffix = "/v1/tables"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.refresh_my_tables()
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "temporarily down")
	assert_true(app.my_tables.is_empty())
	assert_eq(app.screen_kind, "home")

	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	assert_true(fake.api("POST", "/v1/tables", fake.token_for("pt-alice")).ok)
	await app.refresh_my_tables()
	assert_false(app.my_tables_loading)
	assert_eq(app.my_tables_error, "")
	assert_eq(app.my_tables.size(), 1)

	var auth_env := _make_app()
	var auth_app: SymposionApp = auth_env.app
	var auth_fake = auth_env.fake
	await auth_app.start()
	auth_fake.forced_failure_suffix = "/v1/tables"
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
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)

	var bob_env := _bob_app(fake, "/")
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	assert_eq(bob_app.my_tables.size(), 1)
	assert_eq(bob_app.my_tables[0].get("table_id"), "tbl-1")
	await bob_app.open_table("tbl-1")
	assert_eq(bob_app.screen_kind, "table")
	var requests_before_leave: int = fake.requests.size()
	await bob_app.leave_table()
	assert_eq(bob_app.screen_kind, "home")
	assert_true(bob_app.my_tables.is_empty())
	assert_eq(fake.requests[requests_before_leave].method, "DELETE")
	assert_eq(fake.requests[-1].method, "GET")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables")
	assert_eq(fake.requests[-1].token, "token-pt-bob")

	var organizer_env := _make_app()
	var organizer_app: SymposionApp = organizer_env.app
	var organizer_fake = organizer_env.fake
	await organizer_app.start()
	await organizer_app.create_table()
	await organizer_app.navigate_home()
	assert_eq(organizer_app.my_tables.size(), 1)
	await organizer_app.open_table("tbl-1")
	assert_eq(organizer_app.screen_kind, "table")
	var close_request_index: int = organizer_fake.requests.size()
	await organizer_app.close_table()
	assert_eq(organizer_app.screen_kind, "home")
	assert_eq(organizer_app.bridge.path, "/")
	assert_eq(organizer_app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(organizer_app.table.is_empty())
	assert_true(organizer_app.game.is_empty())
	assert_true(organizer_app.my_tables.is_empty())
	var saw_close := false
	var saw_refresh_after_close := false
	for index: int in range(close_request_index, organizer_fake.requests.size()):
		var request: Dictionary = organizer_fake.requests[index]
		var url := str(request.get("url", ""))
		if url.ends_with("/v1/tables/tbl-1/close"):
			saw_close = true
		elif saw_close and str(request.get("method", "")) == "GET" and url.ends_with("/v1/tables"):
			saw_refresh_after_close = true
	assert_true(saw_close)
	assert_true(saw_refresh_after_close)
	await organizer_app.navigate_home()
	assert_eq(organizer_app.screen_kind, "home")
	assert_true(organizer_app.my_tables.is_empty())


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
		if str(request.get("url", "")).contains("/v1/tables"):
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
	assert_true(app.game.is_empty())
	assert_eq(fake.requests.size(), 1)
	assert_eq(fake.requests[0].url, "https://server.test/v1/protocol")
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

	var bridge := _bob_telegram_bridge("/", ClientRouter.invite_start_param("invite-token-1"))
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
	fake.forced_failure_suffix = "/v1/tables/tbl-1"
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

	var bridge := _bob_telegram_bridge("/", ClientRouter.invite_start_param("invite-token-1"))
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
	assert_true(app.game.is_empty())
	assert_eq(app.invitation_token, "")
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_false(app.busy)


func test_reset_session_clears_state_and_ignores_inflight_poll() -> void:
	var fake = FakeContract.new()
	var ids := _setup_game(fake, ["pt-alice", "pt-bob"])
	var bridge := _shared_storage_bridge("/tables/%s" % str(ids.table_id))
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
	assert_eq(app.game.get("status"), "open")

	gated.gate_suffix = "/v1/tables/tbl-1"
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
