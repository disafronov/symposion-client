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
	var config := {"serverUrl": "https://server.test"}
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


func _setup_table(fake: Object, members: Array = ["pt-bob", "pt-carol"]) -> Dictionary:
	var host_token: String = fake.token_for("pt-alice")
	var table_result: ContractResult = fake.api("POST", "/api/v3/tables", host_token)
	var table_id := str(table_result.data.get("table_id", ""))
	var invite: ContractResult = fake.api(
		"POST", "/api/v3/tables/%s/invitations" % table_id, host_token
	)
	for member_id: Variant in members:
		(
			fake
			. api(
				"POST",
				"/api/v3/invitations/accept",
				fake.token_for(str(member_id)),
				{"token": str(invite.data.get("token", ""))},
			)
		)
	return {"table_id": table_id, "token": str(invite.data.get("token", ""))}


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


func test_home_ui_layout_without_join_form_or_empty_table_section() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	await app.start()
	assert_eq(app.screen_kind, "home")
	var create_button := _button(ui, "CreateTableButton")
	assert_not_null(create_button)
	assert_true(create_button.custom_minimum_size.y >= 48.0)
	assert_null(ui.find_child("InviteInput", true, false))
	assert_null(_button(ui, "JoinButton"))
	var text := _text(ui)
	assert_contains(text, "Symposion")
	assert_contains(text, "Digital tables for decisions and games in person")
	assert_not_contains(text, "My tables")
	assert_not_contains(text, "You have no open tables yet")
	assert_not_contains(text, "Join a table")
	assert_not_null(ui.find_child("ResetSessionButton", true, false))
	assert_eq(ui.anchor_right, 1.0)

	await app.create_table()
	var table_id := str(app.table.get("table_id", ""))
	assert_eq(table_id, "tbl-1")
	var invite_toggle := _button(ui, "InviteToggleButton")
	assert_not_null(invite_toggle)
	assert_eq(invite_toggle.text, "Invite [+]")
	invite_toggle.pressed.emit()
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [-]")
	_button(ui, "CreateInviteButton").pressed.emit()
	await wait_for(func() -> bool: return app.invitation_token != "", "invitation token")
	var link_input := ui.find_child("InviteLinkInput", true, false) as LineEdit
	assert_not_null(link_input)
	assert_eq(link_input.text, "https://client.test/join/A7F2/invite-token-1")
	assert_eq(env.bridge.qr_texts[-1], "https://client.test/join/A7F2/invite-token-1")
	var qr := ui.find_child("InviteQR", true, false) as TextureRect
	assert_not_null(qr)
	assert_not_null(qr.texture)


func test_home_table_list_states_roles_and_direct_navigation() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	var content := ui.find_child("Content", true, false)
	assert_eq(content.get_child_count(), 2)
	assert_eq(content.get_child(1).get_child(0).name, "HomeCreateCard")

	assert_true(fake.api("POST", "/api/v3/tables", fake.token_for("pt-alice")).ok)
	await app.refresh_my_tables()
	var home_text := _text(ui)
	assert_contains(home_text, "Table (A7F2)")
	assert_contains(home_text, "Host - Open")
	assert_not_contains(home_text, "My tables")
	assert_not_contains(home_text, "You have no open tables yet")
	assert_not_null(_button(ui, "MyTable_tbl-1"))
	assert_eq(content.get_child(1).get_child(0).name, "HomeTablesCard")
	assert_eq(content.get_child(2).get_child(0).name, "HomeCreateCard")
	_button(ui, "MyTable_tbl-1").pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "table", "table opened")
	assert_eq(app.table.get("table_id"), "tbl-1")

	await app.navigate_home()
	fake.before_response = func(method: String, url: String) -> void:
		if method == "GET" and url.ends_with("/api/v3/tables"):
			assert_true(app.my_tables_loading)
	fake.forced_failure_suffix = "/api/v3/tables"
	fake.forced_failure = ContractResult.failure(500, "internal_error", "temporarily down")
	await app.refresh_my_tables()
	fake.before_response = Callable()
	assert_eq(app.my_tables_error, "temporarily down")
	assert_not_null(ui.find_child("MyTablesError", true, false))
	assert_not_null(_button(ui, "RetryMyTablesButton"))
	assert_null(ui.find_child("MyTablesEmpty", true, false))
	fake.forced_failure = null
	fake.forced_failure_suffix = ""
	_button(ui, "RetryMyTablesButton").pressed.emit()
	await wait_for(func() -> bool: return app.my_tables_error == "", "tables retry")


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


func test_table_heading_host_marker_and_rename() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	var fake = env.fake
	await app.start()
	await app.create_table()
	assert_eq((ui.find_child("TableTitle", true, false) as Label).text, "Table (A7F2)")
	assert_contains((ui.find_child("Member_pt-alice", true, false) as Label).text, "[Host]")
	var name_input := ui.find_child("TableNameInput", true, false) as LineEdit
	assert_not_null(name_input)
	name_input.text = "Friday Games"
	_button(ui, "RenameTableButton").pressed.emit()
	await wait_for(func() -> bool: return app.table.get("name") == "Friday Games", "rename")
	assert_eq((ui.find_child("TableTitle", true, false) as Label).text, "Friday Games (A7F2)")
	var invitation: ContractResult = fake.api(
		"POST", "/api/v3/tables/tbl-1/invitations", fake.token_for("pt-alice")
	)
	(
		fake
		. api(
			"POST",
			"/api/v3/invitations/accept",
			fake.token_for("pt-bob"),
			{"token": str(invitation.data.token)},
		)
	)
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	assert_eq((bob_ui.find_child("TableTitle", true, false) as Label).text, "Friday Games (A7F2)")
	assert_null(bob_ui.find_child("TableNameInput", true, false))
	assert_null(_button(bob_ui, "RenameTableButton"))
	assert_not_null(bob_ui.find_child("LeaveTableButton", true, false))
	assert_null(bob_ui.find_child("CloseTableButton", true, false))


func test_host_profile_composition_ui_creates_generic_request() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	assert_not_null(ui.find_child("ProfilesCard", true, false))
	assert_not_null(ui.find_child("ManualComposeCard", true, false))
	var host_toggle := (
		ui.find_child("ProfileHostParticipation_rock_paper_scissors", true, false) as CheckBox
	)
	assert_not_null(host_toggle)
	assert_false(host_toggle.disabled)
	assert_false(host_toggle.button_pressed)
	assert_not_null(
		ui.find_child("ProfileHostParticipationExplanation_rock_paper_scissors", true, false)
	)
	var bob_recipient := (
		ui.find_child("ProfileRecipient_rock_paper_scissors_pt-bob", true, false) as CheckBox
	)
	assert_not_null(bob_recipient)
	assert_true(bob_recipient.button_pressed)
	bob_recipient.button_pressed = false
	_button(ui, "ComposeProfile_rock_paper_scissors").pressed.emit()
	await wait_for(func() -> bool: return app.notice != "", "profile error")
	assert_true(app.request.is_empty())
	assert_contains(app.notice, "at least 2 recipients")
	assert_eq(app.screen_kind, "table")

	ui.find_child("ProfileRecipient_rock_paper_scissors_pt-bob", true, false).button_pressed = true
	var carol_recipient := (
		ui.find_child("ProfileRecipient_rock_paper_scissors_pt-carol", true, false) as CheckBox
	)
	carol_recipient.button_pressed = true
	ui.find_child("ProfileHostParticipation_rock_paper_scissors", true, false).button_pressed = true
	_button(ui, "ComposeProfile_rock_paper_scissors").pressed.emit()
	await wait_for(func() -> bool: return not app.request.is_empty(), "profile request created")
	assert_eq(app.request.get("title"), "Rock, paper, scissors")
	assert_eq(app.request.get("recipients"), ["pt-alice", "pt-bob", "pt-carol"])
	assert_false(app.request.has("profile_id"))
	assert_not_null(ui.find_child("RequestCard", true, false))
	assert_not_null(_button(ui, "SubmitResponseButton"))
	assert_not_null(_button(ui, "RevealRequestButton"))
	assert_not_null(_button(ui, "CloseRequestButton"))
	assert_not_null(_button(ui, "CancelRequestButton"))

	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	assert_true(bob_app.bundled_profiles.is_empty())
	assert_false(bob_app.profiles_loaded)
	assert_null(bob_ui.find_child("ProfilesCard", true, false))
	assert_null(bob_ui.find_child("ManualComposeCard", true, false))
	assert_null(bob_ui.find_child("ProfileHostParticipation_rock_paper_scissors", true, false))
	assert_null(_button(bob_ui, "RevealRequestButton"))
	assert_not_null(_button(bob_ui, "SubmitResponseButton"))
	var field := bob_ui.find_child("RequestField_choice", true, false) as OptionButton
	assert_not_null(field)
	assert_eq(field.item_count, 3)
	field.select(1)
	_button(bob_ui, "SubmitResponseButton").pressed.emit()
	await wait_for(func() -> bool: return bool(bob_app.request.you.responded), "response submitted")
	assert_not_null(bob_ui.find_child("ResponseRecorded", true, false))
	assert_null(bob_ui.find_child("TableNotice", true, false))


func test_host_participation_control_visible_disabled_with_explanation() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	await app.start()
	await app.create_table()
	var template: Dictionary = app.bundled_profiles[0].request_template
	(
		app
		. bundled_profiles
		. append(
			{
				"profile_id": "fixed_required",
				"name": "Fixed required",
				"description": "Requires the host.",
				"builtin": true,
				"request_template": template,
				"host_participation": "required",
				"host_participation_explanation": "The host always participates.",
				"minimum_recipients": 2,
			}
		)
	)
	(
		app
		. bundled_profiles
		. append(
			{
				"profile_id": "fixed_prohibited",
				"name": "Fixed prohibited",
				"description": "Host observes only.",
				"builtin": true,
				"request_template": template,
				"host_participation": "prohibited",
				"host_participation_explanation": "The host does not answer.",
				"minimum_recipients": 1,
			}
		)
	)
	ui.render()
	var required_toggle := (
		ui.find_child("ProfileHostParticipation_fixed_required", true, false) as CheckBox
	)
	assert_not_null(required_toggle)
	assert_true(required_toggle.disabled)
	assert_true(required_toggle.button_pressed)
	assert_eq(
		(
			(
				ui.find_child("ProfileHostParticipationExplanation_fixed_required", true, false)
				as Label
			)
			. text
		),
		"The host always participates.",
	)
	var prohibited_toggle := (
		ui.find_child("ProfileHostParticipation_fixed_prohibited", true, false) as CheckBox
	)
	assert_not_null(prohibited_toggle)
	assert_true(prohibited_toggle.disabled)
	assert_false(prohibited_toggle.button_pressed)
	assert_eq(
		(
			(
				ui.find_child("ProfileHostParticipationExplanation_fixed_prohibited", true, false)
				as Label
			)
			. text
		),
		"The host does not answer.",
	)


func test_manual_composition_ui_builds_fields_and_submits() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	_button(ui, "ManualCreateRequestButton").pressed.emit()
	await app.poll()
	assert_not_null(ui.find_child("ManualComposeError", true, false))
	_button(ui, "AddSingleChoiceFieldButton").pressed.emit()
	(ui.find_child("ManualFieldKey_0", true, false) as LineEdit).text = "answer"
	(ui.find_child("ManualFieldLabel_0", true, false) as LineEdit).text = "Pick one"
	(ui.find_child("ManualOptionValue_0_0", true, false) as LineEdit).text = "yes"
	(ui.find_child("ManualOptionLabel_0_0", true, false) as LineEdit).text = "Yes"
	(ui.find_child("ManualOptionValue_0_1", true, false) as LineEdit).text = "no"
	(ui.find_child("ManualOptionLabel_0_1", true, false) as LineEdit).text = "No"
	_button(ui, "AddFreeTextFieldButton").pressed.emit()
	(ui.find_child("ManualFieldKey_1", true, false) as LineEdit).text = "note"
	(ui.find_child("ManualFieldLabel_1", true, false) as LineEdit).text = "Note"
	(ui.find_child("ManualFieldMaxLength_1", true, false) as LineEdit).text = "50"
	(ui.find_child("ManualRequestTitleInput", true, false) as LineEdit).text = "Manual question"
	(ui.find_child("ManualRequestContentInput", true, false) as LineEdit).text = "Answer both fields."
	var visibility := ui.find_child("ManualVisibilitySelect", true, false) as OptionButton
	visibility.select(1)
	(ui.find_child("ManualHostParticipation", true, false) as CheckBox).button_pressed = true
	(ui.find_child("ManualRecipient_pt-bob", true, false) as CheckBox).button_pressed = true
	_button(ui, "ManualCreateRequestButton").pressed.emit()
	await wait_for(func() -> bool: return not app.request.is_empty(), "manual request created")
	assert_eq(app.request.get("title"), "Manual question")
	assert_eq(app.request.get("content"), "Answer both fields.")
	assert_eq(app.request.get("response_visibility"), "host_visible")
	assert_eq(app.request.get("recipients"), ["pt-alice", "pt-bob"])
	assert_eq(app.request.get("fields").size(), 2)
	assert_eq(app.request.get("fields")[0].get("type"), "single_choice")
	assert_eq(app.request.get("fields")[0].get("key"), "answer")
	assert_eq(app.request.get("fields")[0].get("options").size(), 2)
	assert_eq(app.request.get("fields")[1].get("type"), "free_text")
	assert_eq(app.request.get("fields")[1].get("key"), "note")
	assert_eq(app.request.get("fields")[1].get("max_length"), 50)
	assert_false(fake.requests[-1].body.has("profile_id"))
	assert_false(fake.requests[-1].body.has("game_type"))


func test_participant_request_ui_submit_visibility_and_no_profile_or_host_actions() -> void:
	var env := _ui_env()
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
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	assert_eq(bob_app.screen_kind, "table")
	assert_eq((bob_ui.find_child("RequestTitle", true, false) as Label).text, "Character sheet")
	assert_eq(
		(bob_ui.find_child("RequestContent", true, false) as Label).text,
		"Fill in your character form fields."
	)
	assert_not_null(bob_ui.find_child("RequestField_name", true, false))
	var class_field := bob_ui.find_child("RequestField_class", true, false) as OptionButton
	assert_not_null(class_field)
	(bob_ui.find_child("RequestField_name", true, false) as LineEdit).text = "Bob"
	class_field.select(0)
	var responses_text := _text(bob_ui.find_child("RequestCard", true, false))
	assert_contains(responses_text, "Not responded")
	assert_not_contains(responses_text, "Bob (@bob_tg) - Warrior")
	_button(bob_ui, "SubmitResponseButton").pressed.emit()
	await wait_for(
		func() -> bool: return bool(bob_app.request.you.responded), "participant response"
	)
	assert_not_null(bob_ui.find_child("ResponseRecorded", true, false))
	var after_submit := _text(bob_ui.find_child("RequestCard", true, false))
	assert_contains(after_submit, "Bob (@bob_tg) - Character name: Bob, Class: Warrior")
	assert_null(_button(bob_ui, "RevealRequestButton"))
	assert_null(_button(bob_ui, "CloseRequestButton"))
	assert_null(_button(bob_ui, "CancelRequestButton"))
	assert_null(bob_ui.find_child("ProfilesCard", true, false))
	assert_null(bob_ui.find_child("ManualComposeCard", true, false))
	assert_true(bob_app.bundled_profiles.is_empty())

	var host_ui: ClientUI = env.ui
	await app.poll()
	assert_null(_button(host_ui, "SubmitResponseButton"))
	assert_not_null(_button(host_ui, "RevealRequestButton"))
	var host_text := _text(host_ui.find_child("RequestCard", true, false))
	assert_contains(host_text, "Character sheet")
	assert_not_contains(host_text, "Bob (@bob_tg) - Character name: Bob")
	_button(host_ui, "RevealRequestButton").pressed.emit()
	await wait_for(func() -> bool: return app.request.get("status") == "revealed", "revealed")
	var revealed_text := _text(host_ui.find_child("RequestCard", true, false))
	assert_contains(revealed_text, "Bob (@bob_tg) - Character name: Bob, Class: Warrior")
	assert_contains(revealed_text, "Status: Revealed")
	assert_not_contains(revealed_text, "winner")
	assert_not_contains(revealed_text, "Winner")


func test_host_visible_ui_and_host_actions() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.submit_response({"name": "Bob", "class": "mage"})
	await app.poll()
	assert_not_null(ui.find_child("NotRecipientNotice", true, false))
	var host_text := _text(ui.find_child("RequestCard", true, false))
	assert_contains(host_text, "Bob (@bob_tg) - Character name: Bob, Class: Mage")
	assert_contains(host_text, "Visibility: Host can view responses")
	_button(ui, "CloseRequestButton").pressed.emit()
	await wait_for(func() -> bool: return app.request.get("status") == "closed", "closed")
	assert_eq(app.screen_kind, "table")
	assert_not_null(_button(ui, "RevealRequestButton"))
	assert_not_null(_button(ui, "CancelRequestButton"))
	_button(ui, "CancelRequestButton").pressed.emit()
	await wait_for(func() -> bool: return app.request.get("status") == "cancelled", "cancelled")
	assert_eq(app.screen_kind, "table")
	assert_null(_button(ui, "CloseRequestButton"))
	assert_null(_button(ui, "RevealRequestButton"))
	assert_null(_button(ui, "CancelRequestButton"))


func test_unknown_field_type_and_visibility_render_safely() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	var request_record := {
		"request_id": "req-future",
		"table_id": "tbl-1",
		"title": "Future request",
		"content": "Rendered safely.",
		"fields": [{"type": "future_composite", "key": "sheet", "label": "Sheet", "future": true}],
		"recipients": ["pt-bob"],
		"response_visibility": "future_visibility",
		"status": "open",
		"responses": {},
	}
	fake.tables["tbl-1"].request_list.append(request_record)
	await app.poll()
	await app.select_request("req-future")
	assert_eq(app.request.get("request_id"), "req-future")
	assert_not_null(ui.find_child("UnsupportedFieldNotice", true, false))
	assert_not_null(ui.find_child("UnsupportedVisibilityNotice", true, false))
	assert_null(_button(ui, "SubmitResponseButton"))
	assert_contains(
		_text(ui.find_child("RequestCard", true, false)), "Unsupported field type: future_composite"
	)


func test_closed_table_ui_returns_home_and_table_actions() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	_button(bob_ui, "LeaveTableButton").pressed.emit()
	await wait_for(func() -> bool: return bob_app.screen_kind == "home", "bob home")
	assert_true(bob_app.table.is_empty())
	_button(ui, "CloseTableButton").pressed.emit()
	assert_not_null(_button(ui, "ConfirmCloseTableButton"))
	_button(ui, "CancelCloseTableButton").pressed.emit()
	assert_not_null(_button(ui, "CloseTableButton"))
	_button(ui, "CloseTableButton").pressed.emit()
	_button(ui, "ConfirmCloseTableButton").pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "home", "host home after close")
	assert_eq(app.screen_message, SymposionApp.MESSAGE_TABLE_CLOSED)
	assert_contains(_text(ui), "This table is closed.")
	assert_null(ui.find_child("TableTitle", true, false))


func test_leave_failure_keeps_member_on_table_with_notice() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	var bob_ui: ClientUI = bob_env.ui
	await bob_app.start()
	fake.forced_failure_suffix = "/members/pt-bob"
	fake.forced_failure = ContractResult.failure(
		409, "conflict", "The table is closed.", "table_closed"
	)
	_button(bob_ui, "LeaveTableButton").pressed.emit()
	await wait_for(func() -> bool: return bob_app.notice != "", "leave failure notice")
	assert_eq(bob_app.screen_kind, "table")
	assert_eq(bob_app.table.get("table_id"), "tbl-1")
	assert_not_null(bob_ui.find_child("TableNotice", true, false))


func test_ui_auth_fatal_join_error_screens_and_reset_button() -> void:
	var env := _ui_env("/join/A7F2/bad-token")
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	await app.start()
	assert_eq(app.screen_kind, "join_error")
	assert_not_null(ui.find_child("ResetSessionButton", true, false))
	assert_not_null(_button(ui, "BackHomeButton"))
	_button(ui, "BackHomeButton").pressed.emit()
	await wait_for(func() -> bool: return app.screen_kind == "home", "home after join error")
	assert_not_null(ui.find_child("ResetSessionButton", true, false))

	var auth_env := _ui_env("/", "", "pt-alice", "Alice")
	var auth_app: SymposionApp = auth_env.app
	var auth_ui: ClientUI = auth_env.ui
	await auth_app.start()
	await auth_app.retry_auth()
	assert_eq(auth_app.screen_kind, "auth")
	assert_not_null(auth_ui.find_child("ResetSessionButton", true, false))
	assert_not_null(_button(auth_ui, "RetryAuthButton"))

	var fatal_env := _ui_env("/", "init-alice", "pt-alice", "Alice", {"serverUrl": "bad url"})
	var fatal_app: SymposionApp = fatal_env.app
	var fatal_ui: ClientUI = fatal_env.ui
	await fatal_app.start()
	assert_eq(fatal_app.screen_kind, "fatal")
	assert_not_null(fatal_ui.find_child("ResetSessionButton", true, false))
	assert_not_null(_button(fatal_ui, "RetryBootButton"))


func test_member_profiles_and_safe_fallbacks_in_requests() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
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
	fake.rename_user("pt-bob", "Bob Wonder")
	await app.poll()
	var member_bob := ui.find_child("Member_pt-bob", true, false) as Label
	assert_eq(member_bob.text, "Bob Wonder (@bob_tg)")
	var member_carol := ui.find_child("Member_pt-carol", true, false) as Label
	assert_eq(member_carol.text, "Carol")
	assert_eq(
		(ui.find_child("Member_pt-alice", true, false) as Label).text, "Alice (@alice_w) [Host]"
	)
	await app.compose_manual_request(_manual_payload(["pt-bob", "pt-carol"], "host_visible"))
	var bob_env := _ui_env("/tables/tbl-1", "init-bob", "pt-bob", "Bob", {}, fake)
	var bob_app: SymposionApp = bob_env.app
	await bob_app.start()
	await bob_app.submit_response({"name": "Bob Wonder", "class": "mage"})
	await app.poll()
	var responses := _text(ui.find_child("RequestCard", true, false))
	assert_contains(responses, "Carol - Not responded")
	assert_contains(responses, "Bob Wonder (@bob_tg) - Character name: Bob Wonder, Class: Mage")


func test_invite_section_toggles_and_persists_expanded_state_on_refresh() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	await app.start()
	await app.create_table()
	await app.create_invitation()
	await wait_for(func() -> bool: return app.invitation_token != "", "token")
	_button(ui, "InviteToggleButton").pressed.emit()
	assert_not_null(ui.find_child("InviteLinkInput", true, false))
	await app.poll()
	assert_not_null(ui.find_child("InviteLinkInput", true, false))
	await app.rename_table("Renamed")
	assert_not_null(ui.find_child("InviteLinkInput", true, false))
	await app.navigate_home()
	await app.open_table("tbl-1")
	assert_eq(_button(ui, "InviteToggleButton").text, "Invite [+]")
	assert_null(ui.find_child("InviteLinkInput", true, false))


func test_scrollbar_aligns_with_viewport_edge_and_preserves_content_padding() -> void:
	var env := _ui_env()
	var app: SymposionApp = env.app
	var ui: ClientUI = env.ui
	tree.root.add_child(ui)
	await app.start()
	await tree.process_frame
	await tree.process_frame
	var content := ui.find_child("Content", true, false) as VBoxContainer
	assert_not_null(content)
	var scroll := ui.find_child("ContentScroll", true, false) as ScrollContainer
	assert_not_null(scroll)
	var topbar := ui.find_child("Topbar", true, false) as Control
	assert_not_null(topbar)
	var footer := ui.find_child("ResetSessionButton", true, false) as Control
	assert_not_null(footer)
	var filler := Control.new()
	filler.custom_minimum_size = Vector2(0, ui.size.y * 2.0)
	content.add_child(filler)
	await tree.process_frame
	await tree.process_frame
	var scrollbar := scroll.get_v_scroll_bar()
	assert_true(scrollbar.visible)
	assert_eq(scroll.position.x, 0.0)
	assert_eq(scroll.size.x, ui.size.x)
	assert_eq(scrollbar.get_global_rect().end.x, ui.size.x)
	var first_card := content.get_child(0) as Control
	assert_not_null(first_card)
	assert_eq(first_card.get_global_rect().position.x, 16.0)
	assert_eq(first_card.get_global_rect().end.x, ui.size.x - 16.0 - scrollbar.size.x)
	assert_eq(topbar.get_global_rect().position.x, 16.0)
	assert_eq(topbar.get_global_rect().end.x, ui.size.x - 16.0)
	assert_eq(footer.get_global_rect().position.x, 16.0)
	assert_eq(footer.get_global_rect().end.x, ui.size.x - 16.0)
