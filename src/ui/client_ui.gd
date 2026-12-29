class_name ClientUI
extends Control

## Mobile-first Godot Control presentation layer. It renders only the state
## exposed by SymposionApp and forwards user intentions to the app.

const COLOR_BG := Color("#f3f4f6")
const COLOR_CARD := Color("#ffffff")
const COLOR_INK := Color("#111827")
const COLOR_MUTED := Color("#4b5563")
const COLOR_LINE := Color("#d1d5db")
const COLOR_ACCENT := Color("#1d4ed8")
const COLOR_ACCENT_HOVER := Color("#2563eb")
const COLOR_ACCENT_PRESSED := Color("#1e40af")
const COLOR_DANGER_BG := Color("#fef2f2")
const COLOR_DANGER_INK := Color("#991b1b")
const COLOR_WARN_BG := Color("#fffbeb")
const COLOR_WARN_INK := Color("#92400e")
const COLOR_BADGE_BG := Color("#e5e7eb")
const COLOR_BADGE_ACCENT := Color("#eff6ff")

var app: SymposionApp
var qr_provider: QrProvider

var _topbar_home: Button
var _who_label: Label
var _session_button: Button
var _scroll: ScrollContainer
var _content: VBoxContainer
var _built := false
var _invite_expanded := false
var _invite_table_id := ""
var _confirm_close_table_id := ""


func bind(p_app: SymposionApp, p_qr_provider: QrProvider) -> void:
	app = p_app
	qr_provider = p_qr_provider
	if not _built:
		_build_shell()
		_built = true
	if not app.changed.is_connected(render):
		app.changed.connect(render)
	render()


func render() -> void:
	if app == null or _content == null:
		return
	var table_id := ""
	if app.screen_kind == "table":
		table_id = str(app.table.get("table_id", ""))
	if table_id != _invite_table_id:
		_invite_expanded = false
		_invite_table_id = table_id
	var saved_scroll := _scroll.scroll_vertical
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_who_label.text = _who_text()
	if app.screen_kind != "table":
		_confirm_close_table_id = ""
	match app.screen_kind:
		"loading":
			_render_loading()
		"fatal":
			_render_fatal()
		"auth":
			_render_auth()
		"home":
			_render_home()
		"joining":
			_render_joining()
		"join_error":
			_render_join_error()
		"not_found":
			_render_not_found()
		"table":
			_render_table()
		_:
			_render_loading()
	_scroll.scroll_vertical = saved_scroll


func _build_shell() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = COLOR_BG
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margins := MarginContainer.new()
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margins.add_theme_constant_override("margin_left", 16)
	margins.add_theme_constant_override("margin_right", 16)
	margins.add_theme_constant_override("margin_top", 12)
	margins.add_theme_constant_override("margin_bottom", 16)
	add_child(margins)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 12)
	margins.add_child(layout)

	var topbar := HBoxContainer.new()
	topbar.add_theme_constant_override("separation", 8)
	layout.add_child(topbar)

	_topbar_home = Button.new()
	_topbar_home.text = "Symposion"
	_topbar_home.flat = true
	_topbar_home.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_topbar_home.add_theme_font_size_override("font_size", 20)
	_topbar_home.add_theme_color_override("font_color", COLOR_INK)
	_topbar_home.add_theme_color_override("font_hover_color", COLOR_INK)
	_topbar_home.add_theme_color_override("font_pressed_color", COLOR_INK)
	_topbar_home.tooltip_text = "Home"
	_topbar_home.pressed.connect(_on_navigate_home_pressed)
	topbar.add_child(_topbar_home)

	_who_label = Label.new()
	_who_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_who_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_who_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_who_label.add_theme_color_override("font_color", COLOR_MUTED)
	_who_label.add_theme_font_size_override("font_size", 13)
	topbar.add_child(_who_label)

	_session_button = Button.new()
	_session_button.name = "ResetSessionButton"
	_session_button.text = "Reset session"
	_session_button.flat = true
	_session_button.tooltip_text = "Clear the stored session and sign in again"
	_session_button.custom_minimum_size = Vector2(0, 48)
	_session_button.add_theme_font_size_override("font_size", 13)
	_session_button.add_theme_color_override("font_color", COLOR_MUTED)
	_session_button.add_theme_color_override("font_hover_color", COLOR_INK)
	_session_button.add_theme_color_override("font_pressed_color", COLOR_INK)
	_session_button.pressed.connect(_on_reset_session_pressed)
	topbar.add_child(_session_button)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	_scroll.add_child(_content)


func _who_text() -> String:
	if app == null or app.session.is_empty():
		return ""
	var user: Variant = app.session.get("user", {})
	if typeof(user) != TYPE_DICTIONARY:
		return ""
	return str(user.get("display_name", ""))


func _render_loading() -> void:
	var card := _add_card()
	_add_label(card, "Loading...", COLOR_MUTED)


func _render_fatal() -> void:
	var card := _add_card()
	_add_title(card, app.screen_title)
	_add_notice(card, app.screen_message, true)
	_add_button(card, "Try again", _on_retry_boot_pressed, true, false, "RetryBootButton")


func _render_auth() -> void:
	var card := _add_card()
	_add_title(card, "Sign in with Telegram")
	_add_label(
		card,
		"Open this link inside Telegram to authenticate and join the table.",
		COLOR_MUTED,
	)
	if app.screen_message != "":
		_add_notice(card, app.screen_message, true)
	_add_button(
		card, "Continue with Telegram", _on_retry_auth_pressed, true, false, "RetryAuthButton"
	)


func _render_home() -> void:
	var card := _add_card()
	_add_title(card, "Digital tables for games in person")
	_add_label(
		card,
		(
			"Create a table, share the link or QR code, and play rock-paper-scissors "
			+ "together. The game is always free."
		),
		COLOR_MUTED,
	)
	if app.screen_message != "":
		_add_notice(card, app.screen_message, true)
	var create_text := "Creating..." if app.busy else "Create a table"
	_add_button(card, create_text, _on_create_table_pressed, true, app.busy, "CreateTableButton")

	_render_my_tables()

	var join_card := _add_card()
	_add_heading(join_card, "Join a table")
	_add_label(join_card, "Invite link or code", COLOR_MUTED, 13)
	var invite_input := LineEdit.new()
	invite_input.name = "InviteInput"
	invite_input.text = app.invite_value
	invite_input.placeholder_text = "https://.../join/TOKEN or TOKEN"
	invite_input.custom_minimum_size = Vector2(0, 48)
	invite_input.add_theme_font_size_override("font_size", 16)
	invite_input.text_submitted.connect(_on_invite_submitted)
	join_card.add_child(invite_input)
	_add_button(join_card, "Join", _on_join_pressed, false, false, "JoinButton")


## Renders the server-authoritative list of the user's open tables on Home.
func _render_my_tables() -> void:
	var card := _add_card()
	card.name = "MyTablesCard"
	_add_heading(card, "My tables")
	if app.my_tables_loading:
		var loading := _add_label(card, "Loading your tables...", COLOR_MUTED)
		loading.name = "MyTablesLoading"
		return
	if app.my_tables_error != "":
		_add_notice(card, app.my_tables_error, true, false, "MyTablesError")
		_add_button(
			card, "Retry", _on_refresh_my_tables_pressed, false, false, "RetryMyTablesButton"
		)
		return
	if app.my_tables.is_empty():
		var empty := _add_label(card, "You have no open tables yet.", COLOR_MUTED)
		empty.name = "MyTablesEmpty"
		return
	var me := app.self_participant_id()
	for table_value: Variant in app.my_tables:
		if typeof(table_value) != TYPE_DICTIONARY:
			continue
		var table: Dictionary = table_value
		var table_id := str(table.get("table_id", ""))
		var table_text := ContractProtocol.table_label(
			str(table.get("name", "")), str(table.get("public_id", ""))
		)
		var button := _add_button(
			card,
			table_text,
			_on_open_table_pressed.bind(table_id),
			false,
			app.busy,
			"MyTable_%s" % table_id
		)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var role := "organizer" if str(table.get("organizer_id", "")) == me else "member"
		var meta_text := (
			"%s - %s"
			% [
				ContractProtocol.table_role_label(role),
				ContractProtocol.table_status_label(str(table.get("status", ""))),
			]
		)
		var meta := _add_label(card, meta_text, COLOR_MUTED, 13)
		meta.name = "MyTableMeta_%s" % table_id


func _render_joining() -> void:
	var card := _add_card()
	_add_title(card, "Joining table")
	_add_label(card, "Joining invite %s..." % app.screen_title, COLOR_MUTED)


func _render_join_error() -> void:
	var card := _add_card()
	_add_title(card, "Unable to join table")
	_add_notice(card, app.screen_message, true)
	_add_label(card, "Invite: %s" % app.screen_title, COLOR_MUTED)
	_add_button(card, "Back to start", _on_navigate_home_pressed, false, false, "BackHomeButton")


func _render_not_found() -> void:
	var card := _add_card()
	_add_title(card, "Page not found")
	_add_label(card, "This link does not point to a table.", COLOR_MUTED)
	_add_button(card, "Back to start", _on_navigate_home_pressed, false, false, "BackHomeButton")


func _render_table() -> void:
	var table := app.table
	var game := app.game
	var me := app.self_participant_id()
	var is_organizer := str(table.get("organizer_id", "")) == me
	var is_closed := str(table.get("status", "")) == "closed"

	var table_card := _add_card()
	var table_label := ContractProtocol.table_label(
		str(table.get("name", "")), str(table.get("public_id", ""))
	)
	var title_label := _add_title(table_card, table_label)
	title_label.name = "TableTitle"
	if is_closed:
		var closed_label := _add_label(table_card, "Closed", COLOR_DANGER_INK, 14)
		closed_label.name = "TableClosedStatus"
	if is_organizer and not is_closed:
		_render_rename_control(table_card)
	_add_heading(table_card, "Members")
	for member_value: Variant in table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var member: Dictionary = member_value
		var participant_id := str(member.get("participant_id", ""))
		var line := _profile_label(participant_id, me)
		if str(member.get("role", "")) == "organizer":
			line += " (organizer)"
		var member_label := _add_label(table_card, line, COLOR_INK)
		member_label.name = "Member_%s" % participant_id

	if app.poll_error != "":
		_add_notice(
			_content,
			"Connection interrupted - retrying...",
			false,
			true,
			"PollErrorNotice",
		)

	if is_organizer and not is_closed:
		_render_invite_card()

	_render_game_card(game, me, is_organizer, is_closed)
	_render_table_actions(table, is_organizer, is_closed)


## Renders distinct membership actions: non-organizers leave, organizers close.
func _render_table_actions(table: Dictionary, is_organizer: bool, is_closed: bool) -> void:
	var table_id := str(table.get("table_id", ""))
	if is_closed:
		_confirm_close_table_id = ""
		return
	var card := _add_card()
	_add_heading(card, "Table actions")
	if is_organizer:
		if _confirm_close_table_id == table_id:
			_add_notice(
				card,
				(
					"Closing the table is final. Invitations are revoked and any open or "
					+ "active game is cancelled. This cannot be undone."
				),
				true,
			)
			_add_button(
				card,
				"Confirm close table",
				_on_confirm_close_pressed,
				true,
				app.busy,
				"ConfirmCloseTableButton",
			)
			_add_button(
				card,
				"Cancel",
				_on_cancel_close_pressed,
				false,
				false,
				"CancelCloseTableButton",
			)
		else:
			_add_label(
				card, "Close the table when everyone is done. Closing is final.", COLOR_MUTED
			)
			_add_button(
				card,
				"Close table",
				_on_close_table_pressed,
				false,
				app.busy,
				"CloseTableButton",
			)
		return
	_add_label(card, "Leave this table and return to the home screen.", COLOR_MUTED)
	_add_button(card, "Leave table", _on_leave_table_pressed, false, app.busy, "LeaveTableButton")


func _render_rename_control(card: VBoxContainer) -> void:
	var name_input := LineEdit.new()
	name_input.name = "TableNameInput"
	name_input.text = str(app.table.get("name", ""))
	name_input.placeholder_text = "Table name"
	name_input.max_length = ContractValidate.TABLE_NAME_MAX_LENGTH
	name_input.custom_minimum_size = Vector2(0, 48)
	name_input.add_theme_font_size_override("font_size", 16)
	card.add_child(name_input)
	_add_button(
		card, "Rename table", _on_rename_table_pressed, false, app.busy, "RenameTableButton"
	)


func _render_invite_card() -> void:
	var card := _add_card()
	var toggle := Button.new()
	toggle.name = "InviteToggleButton"
	toggle.text = "Invite [%s]" % ("-" if _invite_expanded else "+")
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.flat = true
	toggle.custom_minimum_size = Vector2(0, 48)
	toggle.add_theme_font_size_override("font_size", 18)
	toggle.add_theme_color_override("font_color", COLOR_INK)
	toggle.add_theme_color_override("font_hover_color", COLOR_INK)
	toggle.add_theme_color_override("font_pressed_color", COLOR_INK)
	toggle.pressed.connect(_on_toggle_invite_pressed)
	card.add_child(toggle)
	if not _invite_expanded:
		return
	if app.invitation_token == "":
		_add_label(card, "Create a link or QR code to invite people to this table.", COLOR_MUTED)
		_add_button(
			card,
			"Create invite link",
			_on_create_invite_pressed,
			true,
			app.busy,
			"CreateInviteButton",
		)
		return
	var invite_url := app.invite_url()
	_add_label(card, "Share this link, or let someone scan the QR code.", COLOR_MUTED)
	var link_input := LineEdit.new()
	link_input.name = "InviteLinkInput"
	link_input.text = invite_url
	link_input.editable = false
	link_input.select_all_on_focus = true
	link_input.custom_minimum_size = Vector2(0, 48)
	link_input.add_theme_font_size_override("font_size", 14)
	card.add_child(link_input)
	var copy_button := _add_button(
		card,
		"Copy link",
		_on_copy_invite_pressed.bind(invite_url),
		false,
		false,
		"CopyInviteButton"
	)
	copy_button.tooltip_text = invite_url
	if qr_provider != null:
		var texture := qr_provider.texture_for(invite_url)
		if texture != null:
			var qr := TextureRect.new()
			qr.name = "InviteQR"
			qr.texture = texture
			qr.custom_minimum_size = Vector2(220, 220)
			qr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			qr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			qr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			qr.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			card.add_child(qr)
			return
	_add_label(card, "QR unavailable", COLOR_MUTED, 13)


func _render_game_card(game: Dictionary, me: String, is_organizer: bool, is_closed: bool) -> void:
	var card := _add_card()
	if game.is_empty():
		_add_heading(card, "Game")
		if is_closed:
			_add_label(card, "This table is closed.", COLOR_MUTED)
		elif is_organizer:
			_add_label(card, "Choose a game for this table.", COLOR_MUTED)
			_add_game_buttons(card, "Start", "CreateGameButton")
		else:
			_add_label(card, "Waiting for the organizer to choose a game.", COLOR_MUTED)
		if app.notice != "":
			_add_notice(card, app.notice, true)
		return

	var game_type := str(game.get("game_type", ""))
	var status := str(game.get("status", ""))
	var is_rps := game_type == ContractProtocol.RPS_GAME_TYPE
	_add_heading(
		card,
		(
			"%s - %s"
			% [
				ContractProtocol.game_type_label(game_type),
				ContractProtocol.game_status_label(status),
			]
		),
	)
	var players: Array = game.get("players", [])
	if players.is_empty():
		_add_label(card, "No players have joined yet.", COLOR_MUTED)
	else:
		for player_value: Variant in players:
			if typeof(player_value) != TYPE_DICTIONARY:
				continue
			var player: Dictionary = player_value
			var player_id := str(player.get("participant_id", ""))
			var player_text := _profile_label(player_id, me)
			if is_rps:
				var player_status := _player_status(player, game, me)
				if player_status != "":
					player_text += " - %s" % player_status
			var label := _add_label(card, player_text, COLOR_INK)
			label.name = "Player_%s" % player_id

	if not is_rps:
		_add_label(card, "This client does not support game type %s." % game_type, COLOR_MUTED)
		if app.notice != "":
			_add_notice(card, app.notice, true)
		return

	match status:
		"open":
			_render_open_game(card, game, is_organizer, is_closed)
		"active":
			_render_active_game(card, game, is_organizer)
		"completed":
			_render_terminal_game(card, is_organizer, is_closed, "All choices revealed.")
		"cancelled":
			_render_terminal_game(card, is_organizer, is_closed, "Game cancelled.")
		_:
			_add_label(card, "This game state is not supported by this client.", COLOR_MUTED)

	if app.notice != "":
		_add_notice(card, app.notice, true)


func _render_open_game(
	card: VBoxContainer, game: Dictionary, is_organizer: bool, is_closed: bool
) -> void:
	if is_closed:
		_add_label(card, "This table is closed.", COLOR_MUTED)
		return
	var you_role := str(game.get("you", {}).get("role", "observer"))
	if you_role == "observer":
		_add_button(card, "Join as player", _on_join_game_pressed, true, app.busy, "JoinGameButton")
	if is_organizer:
		_add_button(card, "Start game", _on_start_game_pressed, true, app.busy, "StartGameButton")
		if you_role == "observer":
			_add_label(
				card,
				(
					"At least two players are needed. You can join as a player or "
					+ "start the game when everyone has joined."
				),
				COLOR_MUTED,
			)
		else:
			_add_label(
				card, "At least two players are needed before the game can start.", COLOR_MUTED
			)
	elif you_role == "observer":
		_add_label(
			card, "Join as a player, or wait for the organizer to start the game.", COLOR_MUTED
		)
	else:
		_add_label(card, "Waiting for the organizer to start the game.", COLOR_MUTED)


func _render_active_game(card: VBoxContainer, game: Dictionary, is_organizer: bool) -> void:
	var you_role := str(game.get("you", {}).get("role", "observer"))
	if you_role == "player":
		var self_player := app.self_player()
		if not self_player.is_empty() and not bool(self_player.get("submitted", false)):
			_add_label(card, "Choose your move:", COLOR_MUTED)
			var choices := HBoxContainer.new()
			choices.name = "Choices"
			choices.add_theme_constant_override("separation", 8)
			card.add_child(choices)
			var labels := {"rock": "Rock", "paper": "Paper", "scissors": "Scissors"}
			for choice: String in ContractProtocol.RPS_CHOICES:
				var button := Button.new()
				button.name = "Choice%s" % labels[choice]
				button.text = labels[choice]
				button.disabled = app.busy
				button.custom_minimum_size = Vector2(0, 56)
				button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				_style_button(button, false)
				button.pressed.connect(_on_choose_pressed.bind(choice))
				choices.add_child(button)
		else:
			_add_label(card, "Choice submitted. Waiting for the reveal.", COLOR_MUTED)
	else:
		_add_label(
			card,
			"You are observing this game. Choices stay private until the organizer reveals them.",
			COLOR_MUTED,
		)
	if is_organizer:
		_add_label(
			card,
			"Reveal only after every player has submitted. Choices appear for all members at once.",
			COLOR_MUTED,
		)
		_add_button(
			card, "Reveal choices", _on_reveal_game_pressed, true, app.busy, "RevealGameButton"
		)
	else:
		_add_label(card, "Waiting for the organizer to reveal the choices.", COLOR_MUTED)


func _render_terminal_game(
	card: VBoxContainer, is_organizer: bool, is_closed: bool, message: String
) -> void:
	_add_label(card, message, COLOR_INK)
	if is_closed:
		_add_label(card, "This table is closed.", COLOR_MUTED)
	elif is_organizer:
		_add_label(card, "Start another game at this table.", COLOR_MUTED)
		_add_game_buttons(card, "Play", "CreateGameButton")
	else:
		_add_label(card, "Waiting for the organizer to start another game.", COLOR_MUTED)


func _add_game_buttons(card: VBoxContainer, verb: String, button_name: String) -> void:
	var supported := app.supported_game_types()
	if supported.is_empty():
		_add_label(card, "The server does not advertise a supported game.", COLOR_MUTED)
		return
	for game_type: Variant in supported:
		var label := "%s %s" % [verb, ContractProtocol.game_type_label(str(game_type))]
		_add_button(
			card,
			label,
			_on_create_game_pressed.bind(str(game_type)),
			true,
			app.busy,
			button_name,
		)


func _player_status(player: Dictionary, game: Dictionary, me: String) -> String:
	var player_id := str(player.get("participant_id", ""))
	var is_self := player_id == me
	var submitted := bool(player.get("submitted", false))
	var choice: Variant = player.get("choice")
	var has_choice: bool = typeof(choice) == TYPE_STRING and choice != ""
	var status := ""
	match str(game.get("status", "")):
		"open":
			status = "Joined"
		"active":
			if is_self:
				if has_choice:
					status = ContractProtocol.choice_label(choice)
				elif submitted:
					status = "Choice submitted"
				else:
					status = "Choosing..."
			else:
				status = "Ready" if submitted else "Choosing..."
		"completed":
			status = ContractProtocol.choice_label(choice) if has_choice else "No choice"
		"cancelled":
			if is_self and has_choice:
				status = ContractProtocol.choice_label(choice)
			else:
				status = "Submitted" if submitted else "Not submitted"
	return status


func _profile_label(participant_id: String, me: String) -> String:
	var member := _table_member(participant_id)
	var display_name := _profile_text(member, "display_name")
	var username := _profile_text(member, "username")
	if display_name == "" and username == "":
		return "You" if participant_id == me else participant_id
	var label := display_name
	if label == "":
		label = "You" if participant_id == me else participant_id
	if username != "":
		label = "%s (@%s)" % [label, username]
	return label


func _table_member(participant_id: String) -> Dictionary:
	for member_value: Variant in app.table.get("members", []):
		if (
			typeof(member_value) == TYPE_DICTIONARY
			and str(member_value.get("participant_id", "")) == participant_id
		):
			return member_value
	return {}


func _profile_text(member: Dictionary, field: String) -> String:
	var value: Variant = member.get(field)
	if typeof(value) != TYPE_STRING:
		return ""
	return String(value).strip_edges()


func _add_card() -> VBoxContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_CARD
	style.border_color = COLOR_LINE
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel", style)
	_content.add_child(panel)
	var card := VBoxContainer.new()
	card.add_theme_constant_override("separation", 10)
	panel.add_child(card)
	return card


func _add_title(parent: Node, text: String) -> Label:
	return _add_label(parent, text, COLOR_INK, 24)


func _add_heading(parent: Node, text: String) -> Label:
	return _add_label(parent, text, COLOR_INK, 18)


func _add_label(parent: Node, text: String, color: Color, font_size: int = 15) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


func _add_notice(
	parent: Node, text: String, danger: bool = true, warn: bool = false, node_name: String = ""
) -> void:
	var panel := PanelContainer.new()
	if node_name != "":
		panel.name = node_name
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_DANGER_BG if danger else COLOR_WARN_BG
	if warn:
		style.bg_color = COLOR_WARN_BG
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", style)
	parent.add_child(panel)
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override(
		"font_color", COLOR_DANGER_INK if danger and not warn else COLOR_WARN_INK
	)
	label.add_theme_font_size_override("font_size", 14)
	panel.add_child(label)


func _add_button(
	card: VBoxContainer,
	text: String,
	callback: Callable,
	primary: bool,
	disabled: bool,
	node_name: String
) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.disabled = disabled
	button.custom_minimum_size = Vector2(0, 48)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 16)
	_style_button(button, primary)
	button.pressed.connect(callback)
	card.add_child(button)
	return button


func _style_button(button: Button, primary: bool) -> void:
	var normal := StyleBoxFlat.new()
	normal.set_corner_radius_all(10)
	normal.set_content_margin_all(12)
	var hover := normal.duplicate() as StyleBoxFlat
	var pressed := normal.duplicate() as StyleBoxFlat
	var disabled := normal.duplicate() as StyleBoxFlat
	var focus := StyleBoxFlat.new()
	focus.bg_color = Color(0, 0, 0, 0)
	focus.border_color = COLOR_ACCENT
	focus.set_border_width_all(2)
	focus.set_corner_radius_all(10)
	if primary:
		normal.bg_color = COLOR_ACCENT
		hover.bg_color = COLOR_ACCENT_HOVER
		pressed.bg_color = COLOR_ACCENT_PRESSED
		disabled.bg_color = COLOR_ACCENT
		button.add_theme_color_override("font_color", COLOR_CARD)
		button.add_theme_color_override("font_hover_color", COLOR_CARD)
		button.add_theme_color_override("font_pressed_color", COLOR_CARD)
		button.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.7))
	else:
		normal.bg_color = COLOR_CARD
		normal.border_color = COLOR_LINE
		normal.set_border_width_all(1)
		hover.bg_color = Color("#f9fafb")
		hover.border_color = COLOR_LINE
		hover.set_border_width_all(1)
		pressed.bg_color = Color("#eff6ff")
		pressed.border_color = COLOR_LINE
		pressed.set_border_width_all(1)
		disabled.bg_color = COLOR_CARD
		disabled.border_color = COLOR_LINE
		disabled.set_border_width_all(1)
		button.add_theme_color_override("font_color", COLOR_INK)
		button.add_theme_color_override("font_hover_color", COLOR_INK)
		button.add_theme_color_override("font_pressed_color", COLOR_INK)
		button.add_theme_color_override("font_disabled_color", COLOR_MUTED)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("disabled", disabled)
	button.add_theme_stylebox_override("focus", focus)


func _on_retry_boot_pressed() -> void:
	await app.retry_boot()


func _on_retry_auth_pressed() -> void:
	await app.retry_auth()


func _on_reset_session_pressed() -> void:
	await app.reset_session()


func _on_create_table_pressed() -> void:
	await app.create_table()


func _on_refresh_my_tables_pressed() -> void:
	await app.refresh_my_tables()


func _on_open_table_pressed(table_id: String) -> void:
	await app.open_table(table_id)


func _on_join_pressed() -> void:
	var input := _content.find_child("InviteInput", true, false) as LineEdit
	if input != null:
		await app.enter_invite_code(input.text)


func _on_invite_submitted(text: String) -> void:
	await app.enter_invite_code(text)


func _on_navigate_home_pressed() -> void:
	await app.navigate_home()


func _on_toggle_invite_pressed() -> void:
	_invite_expanded = not _invite_expanded
	render()


func _on_leave_table_pressed() -> void:
	await app.leave_table()


func _on_close_table_pressed() -> void:
	_confirm_close_table_id = str(app.table.get("table_id", ""))
	render()


func _on_confirm_close_pressed() -> void:
	_confirm_close_table_id = ""
	await app.close_table()
	render()


func _on_cancel_close_pressed() -> void:
	_confirm_close_table_id = ""
	render()


func _on_create_invite_pressed() -> void:
	await app.create_invitation()


func _on_rename_table_pressed() -> void:
	var input := find_child("TableNameInput", true, false) as LineEdit
	if input != null:
		await app.rename_table(input.text)


func _on_copy_invite_pressed(url: String) -> void:
	DisplayServer.clipboard_set(url)


func _on_create_game_pressed(game_type: String) -> void:
	await app.create_game(game_type)


func _on_join_game_pressed() -> void:
	await app.join_game()


func _on_start_game_pressed() -> void:
	await app.start_game()


func _on_reveal_game_pressed() -> void:
	await app.reveal_game()


func _on_choose_pressed(choice: String) -> void:
	await app.choose(choice)
