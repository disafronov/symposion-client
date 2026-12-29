extends "res://tests/test_case.gd"

const FakeBridge = preload("res://tests/helpers/fake_bridge.gd")
const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const FakeAuth = preload("res://tests/helpers/fake_auth.gd")

var _nodes: Array[Node] = []


func cleanup() -> void:
	for node: Node in _nodes:
		if is_instance_valid(node):
			node.free()
	_nodes = []


func _png_data_url() -> String:
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	return "data:image/png;base64," + Marshalls.raw_to_base64(image.save_png_to_buffer())


func _ui_env(
	path: String = "/",
	init_data: String = "init-alice",
	user_id: String = "pt-alice",
	display_name: String = "Alice",
	config_override: Dictionary = {},
	existing_fake: Object = null
) -> Dictionary:
	var bridge: BrowserBridge = FakeBridge.new()
	bridge.origin_text = "https://client.test"
	bridge.path = path
	bridge.qr_url = _png_data_url()
	var config := {
		"serverUrl": "https://server.test",
	}
	config.merge(config_override, true)
	bridge.set_config(config)
	var fake = existing_fake if existing_fake != null else FakeContract.new()
	var auth = FakeAuth.new()
	auth.init_data_value = init_data
	auth.result = FakeAuth.session_for(user_id, display_name)
	var app := SymposionApp.new(bridge, fake, auth)
	var ui := ClientUI.new()
	ui.name = "ClientUI"
	_nodes.append(ui)
	var qr_provider := QrProvider.new(bridge)
	ui.bind(app, qr_provider)
	return {"app": app, "bridge": bridge, "fake": fake, "auth": auth, "ui": ui}


func _text(node: Node) -> String:
	var result := ""
	if node is Label:
		result += (node as Label).text + "\n"
	elif node is Button:
		result += (node as Button).text + "\n"
	elif node is LineEdit:
		result += (node as LineEdit).text + "\n"
	for child: Node in node.get_children():
		result += _text(child)
	return result


func _button(ui: ClientUI, node_name: String) -> Button:
	return ui.find_child(node_name, true, false) as Button


func test_home_ui_creates_table_and_renders_invite_qr() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	await app.start()
	assert_eq(app.screen_kind, "home")
	var create_button := _button(ui, "CreateTableButton")
	assert_not_null(create_button)
	assert_true(create_button.custom_minimum_size.y >= 48.0)
	assert_not_null(ui.find_child("InviteInput", true, false))
	var join_button := _button(ui, "JoinButton")
	assert_not_null(join_button)
	assert_true(join_button.custom_minimum_size.y >= 48.0)
	assert_eq(ui.anchor_right, 1.0)

	create_button.pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "table", "table screen")
	assert_null(_button(ui, "CreateInviteButton"))
	var invite_toggle := _button(ui, "InviteToggleButton")
	assert_not_null(invite_toggle)
	assert_eq(invite_toggle.text, "Invite [+]")
	assert_true(invite_toggle.custom_minimum_size.y >= 48.0)
	invite_toggle.pressed.emit()
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [-]")
	assert_not_null(ui.find_child("CreateInviteButton", true, false))
	var invite_button := _button(ui, "CreateInviteButton")
	invite_button.pressed.emit()
	await wait_for(func() -> bool: return app.invitation_token != "", "invitation token")
	var link_input := ui.find_child("InviteLinkInput", true, false) as LineEdit
	assert_not_null(link_input)
	assert_eq(link_input.text, "https://client.test/join/A7F2/invite-token-1")
	assert_eq(env.bridge.qr_texts[-1], "https://client.test/join/A7F2/invite-token-1")
	var qr := ui.find_child("InviteQR", true, false) as TextureRect
	assert_not_null(qr)
	assert_not_null(qr.texture)


func test_telegram_deep_link_invite_and_qr_target() -> void:
	var env := _ui_env(
		"/",
		"init-alice",
		"pt-alice",
		"Alice",
		{"telegramAppUrl": "https://t.me/symposion_bot/play"}
	)
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var bridge: BrowserBridge = env.bridge
	await app.start()
	await app.create_table()
	await app.create_invitation()
	var expected := (
		"https://t.me/symposion_bot/play?startapp="
		+ ClientRouter.invite_start_param("invite-token-1", "A7F2").uri_encode()
	)
	assert_eq(app.invite_url(), expected)
	_button(ui, "InviteToggleButton").pressed.emit()
	var link_input := ui.find_child("InviteLinkInput", true, false) as LineEdit
	assert_not_null(link_input)
	assert_eq(link_input.text, expected)
	assert_eq(bridge.qr_texts[-1], expected)
	var qr := ui.find_child("InviteQR", true, false) as TextureRect
	assert_not_null(qr)
	assert_not_null(qr.texture)


func test_table_heading_renders_name_and_organizer_can_rename_it() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	var heading_text := _text(ui)
	assert_contains(heading_text, "Table (A7F2)")
	assert_not_contains(heading_text, "Table (Open)")
	var name_input := ui.find_child("TableNameInput", true, false) as LineEdit
	assert_not_null(name_input)
	assert_eq(name_input.text, "Table")
	var rename_button := _button(ui, "RenameTableButton")
	assert_not_null(rename_button)
	assert_true(rename_button.custom_minimum_size.y >= 48.0)

	name_input.text = "Friday Games"
	rename_button.pressed.emit()
	await wait_for(
		func() -> bool: return str(app.table.get("name", "")) == "Friday Games",
		"renamed table",
	)
	assert_contains(_text(ui), "Friday Games (A7F2)")
	assert_eq(app.table.get("public_id"), "A7F2")
	name_input = ui.find_child("TableNameInput", true, false) as LineEdit
	assert_not_null(name_input)
	assert_eq(name_input.text, "Friday Games")

	name_input.text = " Friday Games"
	rename_button = _button(ui, "RenameTableButton")
	rename_button.pressed.emit()
	await wait_for(func() -> bool: return app.notice != "", "rename error notice")
	assert_contains(_text(ui), "Friday Games (A7F2)")
	assert_eq(app.table.get("name"), "Friday Games")

	fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice"))
	await app.poll()
	assert_eq(app.screen_kind, "home")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_null(ui.find_child("TableTitle", true, false))
	assert_null(ui.find_child("TableClosedStatus", true, false))
	assert_null(_button(ui, "RenameTableButton"))
	assert_null(ui.find_child("TableNameInput", true, false))
	assert_contains(_text(ui), "This table is closed.")


func test_invite_section_toggles_and_persists_expanded_state_on_refresh() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	# The Invite section starts collapsed on entering a table.
	var invite_toggle := _button(ui, "InviteToggleButton")
	assert_not_null(invite_toggle)
	assert_eq(invite_toggle.text, "Invite [+]")
	assert_null(_button(ui, "CreateInviteButton"))
	assert_null(ui.find_child("InviteLinkInput", true, false))
	assert_null(ui.find_child("InviteQR", true, false))
	assert_eq(invite_toggle.get_parent().get_child_count(), 1)

	invite_toggle.pressed.emit()
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [-]")
	var create_button := _button(ui, "CreateInviteButton")
	assert_not_null(create_button)
	create_button.pressed.emit()
	await wait_for(func() -> bool: return app.invitation_token != "", "invitation token")
	assert_not_null(ui.find_child("InviteLinkInput", true, false))
	assert_not_null(_button(ui, "CopyInviteButton"))
	assert_not_null(ui.find_child("InviteQR", true, false))

	# Polling/UI refresh keeps the section expanded within the same table.
	(
		fake
		. api(
			"POST",
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	assert_eq(app.table.get("members", []).size(), 2)
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [-]")
	assert_not_null(ui.find_child("InviteLinkInput", true, false))
	assert_not_null(_button(ui, "CopyInviteButton"))
	assert_not_null(ui.find_child("InviteQR", true, false))

	# Collapsed state also survives a refresh, without hidden controls or gaps.
	_button(ui, "InviteToggleButton").pressed.emit()
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [+]")
	assert_null(ui.find_child("InviteLinkInput", true, false))
	assert_null(ui.find_child("InviteQR", true, false))
	assert_null(_button(ui, "CopyInviteButton"))
	assert_eq(_button(ui, "InviteToggleButton").get_parent().get_child_count(), 1)
	(
		fake
		. api(
			"POST",
			"/v1/invitations/accept",
			fake.token_for("pt-carol"),
			{"token": "invite-token-1"},
		)
	)
	await app.poll()
	assert_eq(app.table.get("members", []).size(), 3)
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [+]")
	assert_null(ui.find_child("InviteLinkInput", true, false))
	assert_null(ui.find_child("InviteQR", true, false))
	assert_null(_button(ui, "CopyInviteButton"))
	assert_eq(_button(ui, "InviteToggleButton").get_parent().get_child_count(), 1)

	# Re-entering the table resets the section to collapsed.
	_button(ui, "InviteToggleButton").pressed.emit()
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [-]")
	await app.navigate_home()
	env.bridge.path = "/tables/tbl-1"
	await app.resolve_route()
	assert_eq(app.screen_kind, "table")
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [+]")
	assert_null(ui.find_child("InviteLinkInput", true, false))


func test_active_game_ui_has_three_choices_and_explicit_reveal() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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

	var choice_rock := _button(ui, "ChoiceRock")
	var choice_paper := _button(ui, "ChoicePaper")
	var choice_scissors := _button(ui, "ChoiceScissors")
	assert_not_null(choice_rock)
	assert_not_null(choice_paper)
	assert_not_null(choice_scissors)
	assert_eq(choice_rock.text, "Rock")
	assert_eq(choice_paper.text, "Paper")
	assert_eq(choice_scissors.text, "Scissors")
	assert_not_null(_button(ui, "RevealGameButton"))

	# Revealing before every player submitted is rejected by the server.
	_button(ui, "RevealGameButton").pressed.emit()
	await wait_for(
		func() -> bool: return app.notice.contains("Every player must submit"),
		"reveal conflict notice"
	)
	assert_eq(app.game.get("status"), "active")

	choice_paper.pressed.emit()
	await wait_for(
		func() -> bool: return bool(app.self_player().get("submitted", false)), "submitted choice"
	)
	assert_null(_button(ui, "ChoiceRock"))
	var submitted_text := _text(ui)
	assert_contains(submitted_text, "Waiting for the reveal.")

	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-bob"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "rock"},
		)
	)
	await app.poll()
	assert_eq(app.game.get("status"), "active")
	var bob_label := ui.find_child("Player_pt-bob", true, false) as Label
	assert_not_null(bob_label)
	assert_eq(bob_label.text, "Bob (@bob_tg) - Ready")
	assert_false(_text(ui).contains("You win"))

	_button(ui, "RevealGameButton").pressed.emit()
	await wait_for(
		func() -> bool: return str(app.game.get("status", "")) == "completed", "completed game"
	)
	var revealed_bob := ui.find_child("Player_pt-bob", true, false) as Label
	assert_not_null(revealed_bob)
	assert_eq(revealed_bob.text, "Bob (@bob_tg) - Rock")
	var revealed_text := _text(ui)
	assert_contains(revealed_text, "All choices revealed.")
	assert_contains(revealed_text, "Completed")
	assert_not_contains(revealed_text, "You win")
	assert_not_contains(revealed_text, "You lose")
	assert_not_contains(revealed_text, "Winner")
	assert_not_null(_button(ui, "CreateGameButton"))

	_button(ui, "CreateGameButton").pressed.emit()
	await wait_for(func() -> bool: return str(app.game.get("status", "")) == "open", "repeat game")
	assert_eq(str(app.game.get("game_id", "")), "game-2")


func test_non_organizer_ui_hides_organizer_controls() -> void:
	var setup_env := _ui_env()
	var setup_app: SymposionApp = setup_env.app
	var fake = setup_env.fake
	await setup_app.start()
	await setup_app.create_table()
	await setup_app.create_invitation()
	await setup_app.create_game("rock_paper_scissors")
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
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/players",
			fake.token_for("pt-alice"),
		)
	)
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/start", fake.token_for("pt-alice"))

	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_null(_button(bob_ui, "RevealGameButton"))
	assert_null(_button(bob_ui, "StartGameButton"))
	assert_null(_button(bob_ui, "CreateInviteButton"))
	assert_null(_button(bob_ui, "CreateGameButton"))
	assert_null(_button(bob_ui, "RenameTableButton"))
	assert_null(bob_ui.find_child("TableNameInput", true, false))
	assert_contains(_text(bob_ui), "Table (A7F2)")
	assert_null(bob_ui.find_child("InviteLinkInput", true, false))
	assert_not_null(_button(bob_ui, "ChoiceRock"))
	assert_eq(bob_bridge.path, "/tables/tbl-1")

	await bob_app.choose("rock")
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/actions",
			fake.token_for("pt-alice"),
			{"game_type": "rock_paper_scissors", "action": "choose", "choice": "paper"},
		)
	)
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/reveal", fake.token_for("pt-alice"))
	await bob_app.poll()
	assert_eq(bob_app.game.get("status"), "completed")
	var revealed_text := _text(bob_ui)
	assert_contains(revealed_text, "All choices revealed.")
	assert_contains((bob_ui.find_child("Player_pt-alice", true, false) as Label).text, "Paper")
	assert_contains((bob_ui.find_child("Player_pt-bob", true, false) as Label).text, "Rock")
	assert_not_contains(revealed_text, "You win")
	assert_not_contains(revealed_text, "You lose")
	assert_null(_button(bob_ui, "RevealGameButton"))
	assert_null(_button(bob_ui, "CreateGameButton"))


func test_closed_table_ui_returns_to_my_tables() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice"))
	await app.poll()
	assert_eq(app.screen_kind, "home")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_not_null(ui.find_child("MyTablesEmpty", true, false))
	assert_null(_button(ui, "MyTable_tbl-1"))
	assert_null(_button(ui, "CreateInviteButton"))
	assert_null(ui.find_child("InviteLinkInput", true, false))
	assert_null(_button(ui, "CreateGameButton"))
	assert_null(_button(ui, "JoinGameButton"))
	assert_null(_button(ui, "StartGameButton"))
	assert_null(_button(ui, "RevealGameButton"))
	assert_null(_button(ui, "RenameTableButton"))
	assert_null(ui.find_child("TableNameInput", true, false))
	assert_null(_button(ui, "LeaveTableButton"))
	assert_null(_button(ui, "CloseTableButton"))
	assert_null(ui.find_child("TableTitle", true, false))
	assert_null(ui.find_child("TableClosedStatus", true, false))
	var text := _text(ui)
	assert_contains(text, "This table is closed.")
	assert_not_contains(text, "Game cancelled.")


func test_ui_auth_fatal_and_join_error_screens() -> void:
	var auth_env := _ui_env("/", "")
	var auth_app: SymposionApp = auth_env.app
	var auth_ui: ClientUI = auth_env.ui
	await auth_app.start()
	assert_eq(auth_app.screen_kind, "auth")
	assert_contains(_text(auth_ui), "Sign in with Telegram")
	var retry := _button(auth_ui, "RetryAuthButton")
	assert_not_null(retry)
	retry.pressed.emit()
	await wait_for(
		func() -> bool: return auth_app.screen_message.contains("inside Telegram"),
		"auth retry message"
	)

	var fatal_env := _ui_env("/", "init-alice", "pt-alice", "Alice", {"serverUrl": 42})
	var fatal_app: SymposionApp = fatal_env.app
	var fatal_ui: ClientUI = fatal_env.ui
	await fatal_app.start()
	assert_eq(fatal_app.screen_kind, "fatal")
	assert_contains(_text(fatal_ui), "Configuration error")
	assert_not_null(_button(fatal_ui, "RetryBootButton"))

	var join_env := _ui_env("/join/missing", "init-bob", "pt-bob", "Bob")
	var join_app: SymposionApp = join_env.app
	var join_ui: ClientUI = join_env.ui
	await join_app.start()
	assert_eq(join_app.screen_kind, "join_error")
	assert_contains(_text(join_ui), "Unable to join table")
	var back := _button(join_ui, "BackHomeButton")
	assert_not_null(back)
	back.pressed.emit()
	await wait_for(func() -> bool: return join_app.screen_kind == "home", "home after back")
	assert_not_null(_button(join_ui, "CreateTableButton"))

	var public_join_env := _ui_env("/join/A7F2/missing", "init-bob", "pt-bob", "Bob")
	var public_join_app: SymposionApp = public_join_env.app
	var public_join_ui: ClientUI = public_join_env.ui
	await public_join_app.start()
	assert_eq(public_join_app.screen_kind, "join_error")
	assert_eq(public_join_app.screen_title, "A7F2")
	var public_join_text := _text(public_join_ui)
	assert_contains(public_join_text, "Invite: A7F2")
	assert_not_contains(public_join_text, "missing")


func test_organizer_observer_ui_can_reveal_but_not_choose() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	await app.create_game("rock_paper_scissors")
	assert_eq(app.game.get("you").get("role"), "observer")
	for user_id: String in ["pt-bob", "pt-carol"]:
		(
			fake
			. api(
				"POST",
				"/v1/invitations/accept",
				fake.token_for(user_id),
				{"token": "invite-token-1"},
			)
		)
		(
			fake
			. api(
				"POST",
				"/v1/tables/tbl-1/games/game-1/players",
				fake.token_for(user_id),
			)
		)
	await app.poll()
	await app.start_game()
	assert_eq(app.game.get("status"), "active")
	assert_null(_button(ui, "ChoiceRock"))
	assert_null(_button(ui, "ChoicePaper"))
	assert_null(_button(ui, "ChoiceScissors"))
	assert_not_null(_button(ui, "RevealGameButton"))
	assert_contains(_text(ui), "You are observing this game.")

	var request_count: int = fake.requests.size()
	await app.choose("rock")
	assert_eq(fake.requests.size(), request_count)
	assert_eq(app.game.get("status"), "active")

	for entry: Array in [["pt-bob", "paper"], ["pt-carol", "scissors"]]:
		(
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
	await app.poll()
	assert_eq(app.game.get("status"), "active")
	assert_null(app.game.get("players")[0].get("choice"))
	assert_null(app.game.get("players")[1].get("choice"))

	_button(ui, "RevealGameButton").pressed.emit()
	await wait_for(
		func() -> bool: return str(app.game.get("status", "")) == "completed", "completed game"
	)
	var bob_label := ui.find_child("Player_pt-bob", true, false) as Label
	var carol_label := ui.find_child("Player_pt-carol", true, false) as Label
	assert_eq(bob_label.text, "Bob (@bob_tg) - Paper")
	assert_eq(carol_label.text, "Carol - Scissors")
	var text := _text(ui)
	assert_contains(text, "All choices revealed.")
	assert_not_contains(text, "You win")
	assert_not_contains(text, "Winner")


func test_home_ui_renders_my_tables_states_roles_and_direct_navigation() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var bridge: BrowserBridge = env.bridge
	var fake = env.fake
	await app.start()
	assert_contains(_text(ui), "My tables")
	assert_not_null(ui.find_child("MyTablesEmpty", true, false))
	assert_contains(_text(ui), "You have no open tables yet.")
	assert_null(ui.find_child("RetryMyTablesButton", true, false))

	var loading_texts: Array = []
	fake.before_response = func(method: String, url: String) -> void:
		if method == "GET" and url.ends_with("/v1/tables"):
			loading_texts.append(_text(ui))
			loading_texts.append(ui.find_child("MyTablesLoading", true, false) != null)
	await app.refresh_my_tables()
	assert_eq(loading_texts.size(), 2)
	assert_contains(str(loading_texts[0]), "Loading your tables...")
	assert_eq(loading_texts[1], true)
	fake.before_response = Callable()

	var first: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	var second: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	assert_true(first.ok)
	assert_true(second.ok)
	var invite: ContractResult = fake.api(
		"POST", "/v1/tables/tbl-1/invitations", fake.token_for("pt-alice")
	)
	(
		fake
		. api(
			"POST",
			"/v1/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": str(invite.data.token)},
		)
	)
	await app.refresh_my_tables()
	assert_null(ui.find_child("MyTablesEmpty", true, false))
	var first_button := _button(ui, "MyTable_tbl-1")
	var second_button := _button(ui, "MyTable_tbl-2")
	assert_not_null(first_button)
	assert_not_null(second_button)
	assert_eq(first_button.text, "Table (A7F2)")
	assert_eq(second_button.text, "Table (B8C3)")
	assert_true(first_button.custom_minimum_size.y >= 48.0)
	assert_eq((ui.find_child("MyTableMeta_tbl-1", true, false) as Label).text, "Organizer - Open")
	assert_eq((ui.find_child("MyTableMeta_tbl-2", true, false) as Label).text, "Organizer - Open")

	var accepts_before := 0
	for request: Dictionary in fake.requests:
		if str(request.get("url", "")).ends_with("/v1/invitations/accept"):
			accepts_before += 1
	second_button.pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "table", "direct table navigation")
	assert_eq(app.table.get("table_id"), "tbl-2")
	assert_eq(bridge.path, "/tables/tbl-2")
	var accepts_after := 0
	for request: Dictionary in fake.requests:
		if str(request.get("url", "")).ends_with("/v1/invitations/accept"):
			accepts_after += 1
	assert_eq(accepts_after, accepts_before)

	fake.forced_failure_suffix = "/v1/tables"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.navigate_home()
	assert_eq(app.screen_kind, "home")
	assert_not_null(ui.find_child("MyTablesError", true, false))
	assert_contains(_text(ui), "temporarily down")
	var retry := _button(ui, "RetryMyTablesButton")
	assert_not_null(retry)
	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	retry.pressed.emit()
	await wait_for(
		func() -> bool: return _button(ui, "MyTable_tbl-1") != null, "tables after retry"
	)
	assert_null(ui.find_child("MyTablesError", true, false))
	assert_not_null(_button(ui, "MyTable_tbl-2"))

	var bob_env := _ui_env("/", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "home")
	assert_eq(bob_app.my_tables.size(), 1)
	assert_eq(bob_app.my_tables[0].get("table_id"), "tbl-1")
	var bob_entry := _button(bob_ui, "MyTable_tbl-1")
	assert_not_null(bob_entry)
	assert_eq(bob_entry.text, "Table (A7F2)")
	assert_eq((bob_ui.find_child("MyTableMeta_tbl-1", true, false) as Label).text, "Member - Open")
	assert_null(_button(bob_ui, "MyTable_tbl-2"))


func test_member_and_player_lists_show_profiles_with_safe_fallbacks() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	fake.users["pt-alice"] = {"init_data": "init-alice"}
	fake.users["pt-bob"] = {
		"display_name": "Bob Builder", "username": "bobby", "init_data": "init-bob"
	}
	fake.users["pt-carol"] = {
		"display_name": "Carol C", "username": null, "init_data": "init-carol"
	}
	fake.users["pt-dave"] = {"init_data": "init-dave"}
	await app.start()
	await app.create_table()
	await app.create_invitation()
	for user_id: String in ["pt-bob", "pt-carol", "pt-dave"]:
		(
			fake
			. api(
				"POST",
				"/v1/invitations/accept",
				fake.token_for(user_id),
				{"token": "invite-token-1"},
			)
		)
	await app.poll()
	assert_eq(app.table.members[0].get("display_name"), null)
	assert_eq(app.table.members[1].get("display_name"), "Bob Builder")
	assert_eq(app.table.members[1].get("username"), "bobby")
	assert_eq(app.table.members[2].get("username"), null)
	assert_false(app.table.members[3].has("display_name"))
	var alice_member := ui.find_child("Member_pt-alice", true, false) as Label
	var bob_member := ui.find_child("Member_pt-bob", true, false) as Label
	var carol_member := ui.find_child("Member_pt-carol", true, false) as Label
	var dave_member := ui.find_child("Member_pt-dave", true, false) as Label
	assert_eq(alice_member.text, "You (organizer)")
	assert_eq(bob_member.text, "Bob Builder (@bobby)")
	assert_eq(carol_member.text, "Carol C")
	assert_eq(dave_member.text, "pt-dave")

	await app.create_game("rock_paper_scissors")
	await app.join_game()
	(
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games/game-1/players",
			fake.token_for("pt-bob"),
		)
	)
	await app.poll()
	var alice_player := ui.find_child("Player_pt-alice", true, false) as Label
	var bob_player := ui.find_child("Player_pt-bob", true, false) as Label
	assert_eq(alice_player.text, "You - Joined")
	assert_eq(bob_player.text, "Bob Builder (@bobby) - Joined")


func test_unknown_game_type_ui_is_safe() -> void:
	var env := _ui_env("/tables/tbl-1")
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	fake.game_types = ["rock_paper_scissors", "future_game"]
	var table: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	assert_true(table.ok)
	var game: ContractResult = (
		fake
		. api(
			"POST",
			"/v1/tables/tbl-1/games",
			fake.token_for("pt-alice"),
			{"game_type": "future_game"},
		)
	)
	assert_true(game.ok)
	await app.start()
	assert_eq(app.screen_kind, "table")
	assert_eq(app.game.get("game_type"), "future_game")
	var text := _text(ui)
	assert_contains(text, "does not support game type future_game")
	assert_null(_button(ui, "ChoiceRock"))
	assert_null(_button(ui, "RevealGameButton"))
	assert_null(_button(ui, "CreateGameButton"))
	var request_count: int = fake.requests.size()
	await app.choose("rock")
	await app.reveal_game()
	assert_eq(fake.requests.size(), request_count)


func test_non_organizer_ui_leave_table_action() -> void:
	var setup_env := _ui_env()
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

	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_null(_button(bob_ui, "CloseTableButton"))
	var leave_button := _button(bob_ui, "LeaveTableButton")
	assert_not_null(leave_button)
	assert_true(leave_button.custom_minimum_size.y >= 48.0)
	leave_button.pressed.emit()
	await wait_for(func() -> bool: return bob_app.screen_kind == "home", "home after leave")
	assert_eq(bob_bridge.path, "/")
	assert_true(bob_app.table.is_empty())
	assert_true(bob_app.game.is_empty())
	assert_not_null(_button(bob_ui, "CreateTableButton"))
	assert_not_null(bob_ui.find_child("MyTablesEmpty", true, false))
	assert_null(_button(bob_ui, "MyTable_tbl-1"))
	assert_null(_button(bob_ui, "LeaveTableButton"))


func test_non_organizer_ui_leave_failure_shows_conflict_without_leaving() -> void:
	var env := _ui_env()
	var fake = env.fake
	_setup_ui_game(fake)
	fake.api("POST", "/v1/tables/tbl-1/games/game-1/start", fake.token_for("pt-alice"))

	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	var bob_bridge: BrowserBridge = bob_env.bridge
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.game.get("status"), "active")
	_button(bob_ui, "LeaveTableButton").pressed.emit()
	await wait_for(func() -> bool: return bob_app.notice != "", "leave conflict notice")
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_bridge.path, "/tables/tbl-1")
	assert_eq(bob_app.table.get("members").size(), 2)
	assert_contains(_text(bob_ui), "A player in an active game cannot leave the table.")
	assert_not_null(_button(bob_ui, "LeaveTableButton"))


func test_organizer_ui_close_table_requires_confirmation() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	await app.create_invitation()
	await app.create_game("rock_paper_scissors")
	assert_null(_button(ui, "LeaveTableButton"))
	var close_button := _button(ui, "CloseTableButton")
	assert_not_null(close_button)
	assert_true(close_button.custom_minimum_size.y >= 48.0)
	assert_null(_button(ui, "ConfirmCloseTableButton"))
	var before: int = fake.requests.size()
	close_button.pressed.emit()
	await wait_for(
		func() -> bool: return _button(ui, "ConfirmCloseTableButton") != null,
		"close confirmation",
	)
	assert_eq(fake.requests.size(), before)
	assert_eq(app.table.get("status"), "open")
	assert_not_null(_button(ui, "CancelCloseTableButton"))
	assert_contains(_text(ui), "cannot be undone")
	_button(ui, "CancelCloseTableButton").pressed.emit()
	assert_null(_button(ui, "ConfirmCloseTableButton"))
	assert_not_null(_button(ui, "CloseTableButton"))
	assert_eq(fake.requests.size(), before)

	_button(ui, "CloseTableButton").pressed.emit()
	await wait_for(
		func() -> bool: return _button(ui, "ConfirmCloseTableButton") != null,
		"close confirmation again",
	)
	_button(ui, "ConfirmCloseTableButton").pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "home", "home after close")
	assert_true(app.table.is_empty())
	assert_true(app.game.is_empty())
	assert_true(app.invitation_token.is_empty())
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_eq(env.bridge.path, "/")
	assert_null(_button(ui, "CloseTableButton"))
	assert_null(_button(ui, "LeaveTableButton"))
	assert_null(_button(ui, "ConfirmCloseTableButton"))
	var text := _text(ui)
	assert_contains(text, "This table is closed.")
	assert_not_contains(text, "Game cancelled.")
	assert_not_null(ui.find_child("MyTablesEmpty", true, false))
	assert_null(_button(ui, "MyTable_tbl-1"))


func test_organizer_ui_close_failure_keeps_table_open_and_shows_notice() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	fake.forced_failure_suffix = "/v1/tables/tbl-1/close"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	_button(ui, "CloseTableButton").pressed.emit()
	await wait_for(
		func() -> bool: return _button(ui, "ConfirmCloseTableButton") != null,
		"close confirmation",
	)
	_button(ui, "ConfirmCloseTableButton").pressed.emit()
	await wait_for(func() -> bool: return app.notice != "", "close failure notice")
	assert_eq(app.table.get("status"), "open")
	assert_eq(app.screen_kind, "table")
	assert_contains(_text(ui), "temporarily down")
	assert_not_null(_button(ui, "CloseTableButton"))


func test_ui_reset_session_button_is_available_on_normal_and_error_screens() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var bridge: BrowserBridge = env.bridge
	var auth = env.auth
	await app.start()
	assert_eq(app.screen_kind, "home")
	var reset := _button(ui, "ResetSessionButton")
	assert_not_null(reset)
	assert_eq(reset.text, "Reset session")
	assert_true(reset.custom_minimum_size.y >= 48.0)
	await app.create_table()
	assert_not_null(_button(ui, "ResetSessionButton"))

	auth.result = ContractResult.failure(401, "unauthorized", "Invalid Telegram init data.")
	_button(ui, "ResetSessionButton").pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "auth", "auth after reset")
	assert_true(app.session.is_empty())
	assert_true(app.table.is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")
	assert_contains(_text(ui), "reopen")
	assert_not_null(_button(ui, "ResetSessionButton"))

	var fatal_env := _ui_env("/", "init-alice", "pt-alice", "Alice", {"serverUrl": 42})
	var fatal_ui: ClientUI = fatal_env.ui
	await fatal_env.app.start()
	assert_not_null(_button(fatal_ui, "ResetSessionButton"))

	var join_env := _ui_env("/join/missing", "init-bob", "pt-bob", "Bob")
	var join_ui: ClientUI = join_env.ui
	await join_env.app.start()
	assert_not_null(_button(join_ui, "ResetSessionButton"))


func _setup_ui_game(fake: Object) -> void:
	var table_result: ContractResult = fake.api("POST", "/v1/tables", fake.token_for("pt-alice"))
	var table_id := str(table_result.data.get("table_id", ""))
	var invitation_result: ContractResult = fake.api(
		"POST", "/v1/tables/%s/invitations" % table_id, fake.token_for("pt-alice")
	)
	var token := str(invitation_result.data.get("token", ""))
	for user_id: String in ["pt-bob"]:
		(
			fake
			. api(
				"POST",
				"/v1/invitations/accept",
				fake.token_for(user_id),
				{"token": token},
			)
		)
	var game_result: ContractResult = (
		fake
		. api(
			"POST",
			"/v1/tables/%s/games" % table_id,
			fake.token_for("pt-alice"),
			{"game_type": "rock_paper_scissors"},
		)
	)
	var game_id := str(game_result.data.get("game_id", ""))
	for user_id: String in ["pt-alice", "pt-bob"]:
		(
			fake
			. api(
				"POST",
				"/v1/tables/%s/games/%s/players" % [table_id, game_id],
				fake.token_for(user_id),
			)
		)
