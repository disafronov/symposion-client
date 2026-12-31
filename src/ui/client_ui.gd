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
const PAGE_MARGIN_HORIZONTAL := 16
const PAGE_MARGIN_TOP := 12
const PAGE_MARGIN_BOTTOM := 16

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
var _composition_error := ""
var _manual_table_id := ""
var _manual_draft: Dictionary = {}
var _profile_table_id := ""
var _profile_host_choice: Dictionary = {}
var _profile_recipient_selection: Dictionary = {}
var _manual_field_serial := 0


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
	_prepare_composition_state(table_id)
	var saved_scroll := _scroll.scroll_vertical
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_who_label.text = _who_text()
	if app.screen_kind != "table":
		_confirm_close_table_id = ""
		_composition_error = ""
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


func _prepare_composition_state(table_id: String) -> void:
	if table_id != _manual_table_id:
		_manual_table_id = table_id
		_manual_draft = {
			"title": "",
			"content": "",
			"visibility": "hidden_until_reveal",
			"fields": [],
			"host_participates": false,
			"recipient_selection": {},
		}
		_manual_field_serial = 0
		_composition_error = ""
	if table_id != _profile_table_id:
		_profile_table_id = table_id
		_profile_host_choice = {}
		_profile_recipient_selection = {}
	if table_id == "":
		return
	var ordinary_ids := _ordinary_member_ids()
	var selection: Dictionary = _manual_draft.get("recipient_selection", {})
	for member_id: String in ordinary_ids:
		if not selection.has(member_id):
			selection[member_id] = true
	_manual_draft["recipient_selection"] = selection
	for profile_value: Variant in app.bundled_profiles:
		if typeof(profile_value) != TYPE_DICTIONARY:
			continue
		var profile_id := str(profile_value.get("profile_id", ""))
		var profile_selection: Dictionary = _profile_recipient_selection.get(profile_id, {})
		for member_id: String in ordinary_ids:
			if not profile_selection.has(member_id):
				profile_selection[member_id] = true
		_profile_recipient_selection[profile_id] = profile_selection


func _ordinary_member_ids() -> Array[String]:
	var ids: Array[String] = []
	var host_id := str(app.table.get("host_id", ""))
	for member_value: Variant in app.table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var participant_id := str(member_value.get("participant_id", ""))
		if participant_id != "" and participant_id != host_id:
			ids.append(participant_id)
	return ids


func _build_shell() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = COLOR_BG
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	# Keep the scroll viewport full-width so its vertical scrollbar reaches the
	# right edge of the available app viewport. Fixed chrome and scroll content
	# keep their horizontal page padding through separate margin containers.
	var margins := MarginContainer.new()
	margins.name = "RootMargins"
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margins.add_theme_constant_override("margin_top", PAGE_MARGIN_TOP)
	margins.add_theme_constant_override("margin_bottom", PAGE_MARGIN_BOTTOM)
	add_child(margins)

	var layout := VBoxContainer.new()
	layout.name = "ShellLayout"
	layout.add_theme_constant_override("separation", 12)
	margins.add_child(layout)

	var header_margins := _horizontal_margins("HeaderMargins")
	layout.add_child(header_margins)
	var topbar := HBoxContainer.new()
	topbar.name = "Topbar"
	topbar.add_theme_constant_override("separation", 8)
	header_margins.add_child(topbar)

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

	_scroll = ScrollContainer.new()
	_scroll.name = "ContentScroll"
	_scroll.scroll_deadzone = 12
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(_scroll)

	var content_margins := _horizontal_margins("ContentMargins")
	content_margins.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(content_margins)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	content_margins.add_child(_content)

	var footer_margins := _horizontal_margins("FooterMargins")
	layout.add_child(footer_margins)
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
	footer_margins.add_child(_session_button)


## Creates a margin container that applies the shared horizontal page padding.
func _horizontal_margins(node_name: String) -> MarginContainer:
	var margins := MarginContainer.new()
	margins.name = node_name
	margins.add_theme_constant_override("margin_left", PAGE_MARGIN_HORIZONTAL)
	margins.add_theme_constant_override("margin_right", PAGE_MARGIN_HORIZONTAL)
	return margins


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
	var heading := _add_title(card, "Symposion")
	heading.name = "HomeHeading"
	_add_label(
		card,
		"Digital tables for decisions and games in person. Create a table and share it.",
		COLOR_MUTED,
	)
	if app.screen_message != "":
		_add_notice(card, app.screen_message, true)
	_render_home_tables()
	var create_card := _add_card()
	create_card.name = "HomeCreateCard"
	var create_text := "Creating..." if app.busy else "Create a table"
	_add_button(
		create_card, create_text, _on_create_table_pressed, true, app.busy, "CreateTableButton"
	)


## Renders the server-authoritative open tables as the first functional Home
## content, without a "My tables" heading or empty-state message.
func _render_home_tables() -> void:
	if app.my_tables_loading:
		var loading_card := _add_card()
		loading_card.name = "HomeTablesCard"
		var loading := _add_label(loading_card, "Loading your tables...", COLOR_MUTED)
		loading.name = "MyTablesLoading"
		return
	if app.my_tables_error != "":
		var error_card := _add_card()
		error_card.name = "HomeTablesCard"
		_add_notice(error_card, app.my_tables_error, true, false, "MyTablesError")
		_add_button(
			error_card, "Retry", _on_refresh_my_tables_pressed, false, false, "RetryMyTablesButton"
		)
		return
	if app.my_tables.is_empty():
		return
	var card := _add_card()
	card.name = "HomeTablesCard"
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
		var role := "host" if str(table.get("host_id", "")) == me else "member"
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
	var me := app.self_participant_id()
	var is_host := str(table.get("host_id", "")) == me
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
	if is_host and not is_closed:
		_render_rename_control(table_card)
	_add_heading(table_card, "Members")
	for member_value: Variant in table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var member: Dictionary = member_value
		var participant_id := str(member.get("participant_id", ""))
		var line := _profile_label(participant_id, me)
		if str(member.get("role", "")) == "host":
			line += " [Host]"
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
	if app.notice != "":
		_add_notice(_content, app.notice, true, false, "TableNotice")

	if is_host and not is_closed:
		_render_invite_card()
	_render_requests_list()
	_render_request_detail(is_host, is_closed)
	if is_host and not is_closed:
		_render_host_composition()
	_render_table_actions(table, is_host, is_closed)


func _render_requests_list() -> void:
	var card := _add_card()
	card.name = "RequestsCard"
	_add_heading(card, "Requests")
	if app.requests.is_empty():
		_add_label(card, "No requests yet.", COLOR_MUTED)
		return
	for summary_value: Variant in app.requests:
		if typeof(summary_value) != TYPE_DICTIONARY:
			continue
		var summary: Dictionary = summary_value
		var request_id := str(summary.get("request_id", ""))
		var label := (
			"%s - %s"
			% [
				str(summary.get("title", "")),
				ContractProtocol.request_status_label(str(summary.get("status", ""))),
			]
		)
		var button := _add_button(
			card,
			label,
			_on_select_request_pressed.bind(request_id),
			false,
			app.busy,
			"RequestSummary_%s" % request_id
		)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		if request_id == app.selected_request_id:
			button.add_theme_color_override("font_color", COLOR_ACCENT)


func _render_request_detail(is_host: bool, is_closed: bool) -> void:
	var request := app.request
	if request.is_empty():
		return
	var card := _add_card()
	card.name = "RequestCard"
	var title_label := _add_heading(card, str(request.get("title", "")))
	title_label.name = "RequestTitle"
	var status_text := (
		"Status: %s" % ContractProtocol.request_status_label(str(request.get("status", "")))
	)
	var status_label := _add_label(card, status_text, COLOR_MUTED, 13)
	status_label.name = "RequestStatus"
	var visibility := str(request.get("response_visibility", ""))
	var visibility_label := _add_label(
		card,
		"Visibility: %s" % ContractProtocol.response_visibility_label(visibility),
		COLOR_MUTED,
		13
	)
	visibility_label.name = "RequestVisibility"
	var content_label := _add_label(card, str(request.get("content", "")), COLOR_INK)
	content_label.name = "RequestContent"

	var fields: Array = request.get("fields", [])
	var fields_supported := _render_request_fields(card, fields)
	var visibility_supported := ContractProtocol.is_known_response_visibility(visibility)
	if not visibility_supported:
		_add_notice(
			card,
			"This request uses a response visibility mode this client does not support.",
			true,
			false,
			"UnsupportedVisibilityNotice",
		)
	if not fields_supported:
		_add_notice(
			card,
			"This request contains an unsupported input field type.",
			true,
			false,
			"UnsupportedFieldNotice",
		)

	var status := str(request.get("status", ""))
	var you: Dictionary = request.get("you", {})
	var is_recipient := bool(you.get("is_recipient", false))
	var responded := bool(you.get("responded", false))
	if is_recipient:
		if status == "open" and not responded:
			if fields_supported and visibility_supported:
				_add_button(
					card,
					"Submit response",
					_on_submit_response_pressed,
					true,
					app.busy,
					"SubmitResponseButton"
				)
		elif responded:
			var recorded := _add_label(card, "Response recorded.", COLOR_INK)
			recorded.name = "ResponseRecorded"
		elif status != "open":
			_add_label(card, "This request is no longer accepting responses.", COLOR_MUTED)
	else:
		var observer := _add_label(card, "You are not a recipient of this request.", COLOR_MUTED)
		observer.name = "NotRecipientNotice"

	_render_request_responses(card, request, fields)

	if is_host and not is_closed and visibility_supported:
		_render_request_host_actions(card, status)


func _render_request_fields(card: VBoxContainer, fields: Array) -> bool:
	var all_supported := true
	for field_value: Variant in fields:
		if typeof(field_value) != TYPE_DICTIONARY:
			all_supported = false
			continue
		var field: Dictionary = field_value
		var field_type := str(field.get("type", ""))
		var field_key := str(field.get("key", ""))
		var field_label := str(field.get("label", field_key))
		match field_type:
			"single_choice":
				var label := _add_label(card, field_label, COLOR_MUTED, 13)
				label.name = "FieldLabel_%s" % field_key
				var options := OptionButton.new()
				options.mouse_filter = Control.MOUSE_FILTER_PASS
				options.name = "RequestField_%s" % field_key
				options.custom_minimum_size = Vector2(0, 48)
				options.add_theme_font_size_override("font_size", 16)
				var option_values: Array = []
				for option_value: Variant in field.get("options", []):
					if typeof(option_value) != TYPE_DICTIONARY:
						continue
					var option: Dictionary = option_value
					var value := str(option.get("value", ""))
					var option_label := str(option.get("label", value))
					options.add_item(option_label)
					options.set_item_metadata(options.item_count - 1, value)
					option_values.append(value)
				if options.item_count > 0:
					options.select(0)
				card.add_child(options)
			"free_text":
				var label := _add_label(card, field_label, COLOR_MUTED, 13)
				label.name = "FieldLabel_%s" % field_key
				var input := LineEdit.new()
				input.name = "RequestField_%s" % field_key
				input.max_length = int(field.get("max_length", 200))
				input.custom_minimum_size = Vector2(0, 48)
				input.add_theme_font_size_override("font_size", 16)
				input.placeholder_text = field_label
				card.add_child(input)
			_:
				all_supported = false
				var unsupported := _add_label(
					card,
					"Unsupported field type: %s" % field_type,
					COLOR_DANGER_INK,
				)
				unsupported.name = "UnsupportedField_%s" % field_key
	return all_supported


func _render_request_responses(card: VBoxContainer, request: Dictionary, fields: Array) -> void:
	_add_heading(card, "Responses")
	var me := app.self_participant_id()
	var responses: Array = request.get("responses", [])
	var recipients: Array = request.get("recipients", [])
	var any := false
	for index: int in responses.size():
		if typeof(responses[index]) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = responses[index]
		var participant_id := str(entry.get("participant_id", ""))
		var responded := bool(entry.get("responded", false))
		var content: Variant = entry.get("content")
		var text := _profile_label(participant_id, me)
		if responded:
			if typeof(content) == TYPE_DICTIONARY:
				var formatted := _format_response_content(content, fields)
				text += " - %s" % (formatted if formatted != "" else "Submitted")
			else:
				text += " - Submitted"
		else:
			text += " - Not responded"
		var label := _add_label(card, text, COLOR_INK)
		label.name = "Response_%s" % participant_id
		any = true
	if not any:
		_add_label(card, "No recipients.", COLOR_MUTED)


func _format_response_content(content: Dictionary, fields: Array) -> String:
	var parts: Array[String] = []
	for field_value: Variant in fields:
		if typeof(field_value) != TYPE_DICTIONARY:
			continue
		var field: Dictionary = field_value
		var key := str(field.get("key", ""))
		if not content.has(key):
			continue
		var value: Variant = content.get(key)
		var display := _format_field_value(field, value)
		parts.append("%s: %s" % [str(field.get("label", key)), display])
	return ", ".join(parts)


func _format_field_value(field: Dictionary, value: Variant) -> String:
	if str(field.get("type", "")) == "single_choice" and typeof(value) == TYPE_STRING:
		for option_value: Variant in field.get("options", []):
			if (
				typeof(option_value) == TYPE_DICTIONARY
				and str(option_value.get("value", "")) == String(value)
			):
				return str(option_value.get("label", String(value)))
	if typeof(value) == TYPE_STRING:
		return String(value)
	return JSON.stringify(value)


func _render_request_host_actions(card: VBoxContainer, status: String) -> void:
	if status != "open" and status != "closed":
		return
	_add_heading(card, "Host actions")
	if status == "open":
		_add_button(
			card,
			"Close collection",
			_on_close_request_pressed,
			false,
			app.busy,
			"CloseRequestButton"
		)
	_add_button(
		card, "Reveal responses", _on_reveal_request_pressed, true, app.busy, "RevealRequestButton"
	)
	_add_button(
		card, "Cancel request", _on_cancel_request_pressed, false, app.busy, "CancelRequestButton"
	)


func _render_table_actions(table: Dictionary, is_host: bool, is_closed: bool) -> void:
	var table_id := str(table.get("table_id", ""))
	if is_closed:
		_confirm_close_table_id = ""
		return
	var card := _add_card()
	_add_heading(card, "Table actions")
	if is_host:
		if _confirm_close_table_id == table_id:
			_add_notice(
				card,
				(
					"Closing the table is final. Invitations are revoked and any open or "
					+ "closed request is cancelled. This cannot be undone."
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
	toggle.mouse_filter = Control.MOUSE_FILTER_PASS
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


func _render_host_composition() -> void:
	_render_profile_composition()
	_render_manual_composition()


func _render_profile_composition() -> void:
	var card := _add_card()
	card.name = "ProfilesCard"
	_add_heading(card, "Built-in profiles")
	if app.profiles_error != "":
		_add_notice(card, app.profiles_error, true, false, "ProfilesError")
		return
	if app.bundled_profiles.is_empty():
		_add_label(card, "No bundled profiles are available.", COLOR_MUTED)
		return
	for profile_value: Variant in app.bundled_profiles:
		if typeof(profile_value) != TYPE_DICTIONARY:
			continue
		var profile: Dictionary = profile_value
		var profile_id := str(profile.get("profile_id", ""))
		_add_heading(card, str(profile.get("name", profile_id)))
		_add_label(card, str(profile.get("description", "")), COLOR_MUTED, 13)
		var template: Dictionary = profile.get("request_template", {})
		_add_label(
			card,
			"%s: %s" % [str(template.get("title", "")), str(template.get("content", ""))],
			COLOR_MUTED,
			13
		)
		var stored_choice := bool(_profile_host_choice.get(profile_id, false))
		var state := HostProfileToolkit.host_participation_state(profile, stored_choice)
		var host_toggle := _new_checkbox()
		host_toggle.mouse_filter = Control.MOUSE_FILTER_PASS
		host_toggle.name = "ProfileHostParticipation_%s" % profile_id
		host_toggle.text = "Participate as a recipient"
		host_toggle.button_pressed = bool(state.checked)
		host_toggle.disabled = bool(state.disabled)
		host_toggle.custom_minimum_size = Vector2(0, 48)
		card.add_child(host_toggle)
		var explanation := str(state.explanation)
		if explanation != "":
			var explanation_label := _add_label(card, explanation, COLOR_MUTED, 13)
			explanation_label.name = "ProfileHostParticipationExplanation_%s" % profile_id
		var ordinary_ids := _ordinary_member_ids()
		var selection: Dictionary = _profile_recipient_selection.get(profile_id, {})
		for member_id: String in ordinary_ids:
			var recipient_toggle := _new_checkbox()
			recipient_toggle.mouse_filter = Control.MOUSE_FILTER_PASS
			recipient_toggle.name = "ProfileRecipient_%s_%s" % [profile_id, member_id]
			recipient_toggle.text = _profile_label(member_id, app.self_participant_id())
			recipient_toggle.button_pressed = bool(selection.get(member_id, true))
			recipient_toggle.disabled = app.busy
			recipient_toggle.custom_minimum_size = Vector2(0, 48)
			card.add_child(recipient_toggle)
		var minimum_label := _add_label(
			card,
			"Requires at least %d explicit recipients." % int(profile.get("minimum_recipients", 1)),
			COLOR_MUTED,
			13
		)
		minimum_label.name = "ProfileMinimum_%s" % profile_id
		var compose_label := "Create request from %s" % str(profile.get("name", profile_id))
		_add_button(
			card,
			compose_label,
			_on_compose_profile_pressed.bind(profile),
			true,
			app.busy,
			"ComposeProfile_%s" % profile_id
		)


func _render_manual_composition() -> void:
	var card := _add_card()
	card.name = "ManualComposeCard"
	_add_heading(card, "Compose a manual request")
	var title_input := LineEdit.new()
	title_input.name = "ManualRequestTitleInput"
	title_input.text = str(_manual_draft.get("title", ""))
	title_input.placeholder_text = "Title"
	title_input.max_length = ContractValidate.REQUEST_TITLE_MAX_LENGTH
	title_input.custom_minimum_size = Vector2(0, 48)
	title_input.add_theme_font_size_override("font_size", 16)
	card.add_child(title_input)
	var content_input := LineEdit.new()
	content_input.name = "ManualRequestContentInput"
	content_input.text = str(_manual_draft.get("content", ""))
	content_input.placeholder_text = "Prompt or description"
	content_input.max_length = ContractValidate.REQUEST_CONTENT_MAX_LENGTH
	content_input.custom_minimum_size = Vector2(0, 48)
	content_input.add_theme_font_size_override("font_size", 16)
	card.add_child(content_input)

	var visibility_select := OptionButton.new()
	visibility_select.mouse_filter = Control.MOUSE_FILTER_PASS
	visibility_select.name = "ManualVisibilitySelect"
	visibility_select.custom_minimum_size = Vector2(0, 48)
	visibility_select.add_theme_font_size_override("font_size", 16)
	for index: int in ContractProtocol.RESPONSE_VISIBILITIES.size():
		var visibility: String = ContractProtocol.RESPONSE_VISIBILITIES[index]
		visibility_select.add_item(ContractProtocol.response_visibility_label(visibility))
		visibility_select.set_item_metadata(index, visibility)
		if visibility == str(_manual_draft.get("visibility", "hidden_until_reveal")):
			visibility_select.select(index)
	card.add_child(visibility_select)

	_add_heading(card, "Fields")
	var fields: Array = _manual_draft.get("fields", [])
	for field_index: int in fields.size():
		_render_manual_field_editor(card, field_index, fields[field_index])
	var add_buttons := HBoxContainer.new()
	add_buttons.add_theme_constant_override("separation", 8)
	card.add_child(add_buttons)
	var add_choice := Button.new()
	add_choice.mouse_filter = Control.MOUSE_FILTER_PASS
	add_choice.name = "AddSingleChoiceFieldButton"
	add_choice.text = "Add single choice"
	add_choice.custom_minimum_size = Vector2(0, 48)
	add_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(add_choice, false)
	add_choice.pressed.connect(_on_add_field_pressed.bind("single_choice"))
	add_buttons.add_child(add_choice)
	var add_text := Button.new()
	add_text.mouse_filter = Control.MOUSE_FILTER_PASS
	add_text.name = "AddFreeTextFieldButton"
	add_text.text = "Add free text"
	add_text.custom_minimum_size = Vector2(0, 48)
	add_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(add_text, false)
	add_text.pressed.connect(_on_add_field_pressed.bind("free_text"))
	add_buttons.add_child(add_text)

	_add_heading(card, "Recipients")
	var ordinary_ids := _ordinary_member_ids()
	var manual_selection: Dictionary = _manual_draft.get("recipient_selection", {})
	for member_id: String in ordinary_ids:
		var toggle := _new_checkbox()
		toggle.mouse_filter = Control.MOUSE_FILTER_PASS
		toggle.name = "ManualRecipient_%s" % member_id
		toggle.text = _profile_label(member_id, app.self_participant_id())
		toggle.button_pressed = bool(manual_selection.get(member_id, true))
		toggle.disabled = app.busy
		toggle.custom_minimum_size = Vector2(0, 48)
		card.add_child(toggle)
	var host_toggle := _new_checkbox()
	host_toggle.mouse_filter = Control.MOUSE_FILTER_PASS
	host_toggle.name = "ManualHostParticipation"
	host_toggle.text = "Participate as a recipient"
	host_toggle.button_pressed = bool(_manual_draft.get("host_participates", false))
	host_toggle.disabled = app.busy
	host_toggle.custom_minimum_size = Vector2(0, 48)
	card.add_child(host_toggle)

	if _composition_error != "":
		_add_notice(card, _composition_error, true, false, "ManualComposeError")
	_add_button(
		card,
		"Create request",
		_on_manual_create_pressed,
		true,
		app.busy,
		"ManualCreateRequestButton"
	)


func _render_manual_field_editor(card: VBoxContainer, field_index: int, field: Dictionary) -> void:
	var field_type := str(field.get("type", "free_text"))
	var type_label := _add_label(
		card,
		"Field %d - %s" % [field_index + 1, ContractProtocol.field_type_label(field_type)],
		COLOR_INK,
		14
	)
	type_label.name = "ManualFieldType_%d" % field_index
	var key_input := LineEdit.new()
	key_input.name = "ManualFieldKey_%d" % field_index
	key_input.text = str(field.get("key", ""))
	key_input.placeholder_text = "Field key (a-z, 0-9, _)"
	key_input.max_length = ContractValidate.FIELD_KEY_MAX_LENGTH
	key_input.custom_minimum_size = Vector2(0, 48)
	key_input.add_theme_font_size_override("font_size", 16)
	card.add_child(key_input)
	var label_input := LineEdit.new()
	label_input.name = "ManualFieldLabel_%d" % field_index
	label_input.text = str(field.get("label", ""))
	label_input.placeholder_text = "Field label"
	label_input.max_length = ContractValidate.FIELD_LABEL_MAX_LENGTH
	label_input.custom_minimum_size = Vector2(0, 48)
	label_input.add_theme_font_size_override("font_size", 16)
	card.add_child(label_input)
	if field_type == "single_choice":
		var options: Array = field.get("options", [])
		for option_index: int in options.size():
			var option: Dictionary = options[option_index]
			var option_row := HBoxContainer.new()
			option_row.add_theme_constant_override("separation", 6)
			card.add_child(option_row)
			var value_input := LineEdit.new()
			value_input.name = "ManualOptionValue_%d_%d" % [field_index, option_index]
			value_input.text = str(option.get("value", ""))
			value_input.placeholder_text = "Value"
			value_input.max_length = ContractValidate.CHOICE_VALUE_MAX_LENGTH
			value_input.custom_minimum_size = Vector2(0, 44)
			value_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			option_row.add_child(value_input)
			var option_label_input := LineEdit.new()
			option_label_input.name = "ManualOptionLabel_%d_%d" % [field_index, option_index]
			option_label_input.text = str(option.get("label", ""))
			option_label_input.placeholder_text = "Option label"
			option_label_input.max_length = ContractValidate.FIELD_LABEL_MAX_LENGTH
			option_label_input.custom_minimum_size = Vector2(0, 44)
			option_label_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			option_row.add_child(option_label_input)
			if options.size() > 2:
				var remove_option := Button.new()
				remove_option.mouse_filter = Control.MOUSE_FILTER_PASS
				remove_option.name = "RemoveOption_%d_%d" % [field_index, option_index]
				remove_option.text = "Remove"
				remove_option.custom_minimum_size = Vector2(0, 44)
				_style_button(remove_option, false)
				remove_option.pressed.connect(
					_on_remove_option_pressed.bind(field_index, option_index)
				)
				option_row.add_child(remove_option)
		_add_button(
			card,
			"Add option",
			_on_add_option_pressed.bind(field_index),
			false,
			app.busy,
			"AddOption_%d" % field_index
		)
	else:
		var max_input := LineEdit.new()
		max_input.name = "ManualFieldMaxLength_%d" % field_index
		max_input.text = str(int(field.get("max_length", 200)))
		max_input.placeholder_text = "Maximum length"
		max_input.custom_minimum_size = Vector2(0, 48)
		max_input.add_theme_font_size_override("font_size", 16)
		card.add_child(max_input)
	_add_button(
		card,
		"Remove field",
		_on_remove_field_pressed.bind(field_index),
		false,
		false,
		"RemoveField_%d" % field_index
	)


func _capture_manual_form() -> void:
	var title_input := find_child("ManualRequestTitleInput", true, false) as LineEdit
	if title_input != null:
		_manual_draft["title"] = title_input.text
	var content_input := find_child("ManualRequestContentInput", true, false) as LineEdit
	if content_input != null:
		_manual_draft["content"] = content_input.text
	var visibility_select := find_child("ManualVisibilitySelect", true, false) as OptionButton
	if visibility_select != null and visibility_select.selected >= 0:
		_manual_draft["visibility"] = str(
			visibility_select.get_item_metadata(visibility_select.selected)
		)
	var host_toggle := find_child("ManualHostParticipation", true, false) as CheckBox
	if host_toggle != null:
		_manual_draft["host_participates"] = host_toggle.button_pressed
	var selection: Dictionary = _manual_draft.get("recipient_selection", {})
	for member_id: String in _ordinary_member_ids():
		var toggle := find_child("ManualRecipient_%s" % member_id, true, false) as CheckBox
		if toggle != null:
			selection[member_id] = toggle.button_pressed
	_manual_draft["recipient_selection"] = selection
	var fields: Array = _manual_draft.get("fields", [])
	for field_index: int in fields.size():
		if typeof(fields[field_index]) != TYPE_DICTIONARY:
			continue
		var field: Dictionary = fields[field_index]
		var key_input := find_child("ManualFieldKey_%d" % field_index, true, false) as LineEdit
		if key_input != null:
			field["key"] = key_input.text
		var label_input := find_child("ManualFieldLabel_%d" % field_index, true, false) as LineEdit
		if label_input != null:
			field["label"] = label_input.text
		if str(field.get("type", "")) == "single_choice":
			var options: Array = field.get("options", [])
			for option_index: int in options.size():
				if typeof(options[option_index]) != TYPE_DICTIONARY:
					continue
				var option: Dictionary = options[option_index]
				var value_input := (
					find_child("ManualOptionValue_%d_%d" % [field_index, option_index], true, false)
					as LineEdit
				)
				if value_input != null:
					option["value"] = value_input.text
				var option_label_input := (
					find_child("ManualOptionLabel_%d_%d" % [field_index, option_index], true, false)
					as LineEdit
				)
				if option_label_input != null:
					option["label"] = option_label_input.text
				options[option_index] = option
			field["options"] = options
		else:
			var max_input := (
				find_child("ManualFieldMaxLength_%d" % field_index, true, false) as LineEdit
			)
			if max_input != null:
				var trimmed := max_input.text.strip_edges()
				if trimmed.is_valid_int():
					field["max_length"] = int(trimmed)
				else:
					field["max_length"] = 0
		fields[field_index] = field
	_manual_draft["fields"] = fields


func _manual_payload() -> Dictionary:
	var fields: Array = []
	for field_value: Variant in _manual_draft.get("fields", []):
		if typeof(field_value) != TYPE_DICTIONARY:
			continue
		var field: Dictionary = field_value
		if str(field.get("type", "")) == "single_choice":
			var options: Array = []
			for option_value: Variant in field.get("options", []):
				if typeof(option_value) == TYPE_DICTIONARY:
					(
						options
						. append(
							{
								"value": str(option_value.get("value", "")),
								"label": str(option_value.get("label", "")),
							}
						)
					)
			(
				fields
				. append(
					{
						"type": "single_choice",
						"key": str(field.get("key", "")),
						"label": str(field.get("label", "")),
						"options": options,
					}
				)
			)
		else:
			(
				fields
				. append(
					{
						"type": "free_text",
						"key": str(field.get("key", "")),
						"label": str(field.get("label", "")),
						"max_length": int(field.get("max_length", 0)),
					}
				)
			)
	var recipients: Array = []
	var selection: Dictionary = _manual_draft.get("recipient_selection", {})
	var host_participates := bool(_manual_draft.get("host_participates", false))
	var host_id := str(app.table.get("host_id", ""))
	for member_value: Variant in app.table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var participant_id := str(member_value.get("participant_id", ""))
		if participant_id == host_id:
			if host_participates:
				recipients.append(participant_id)
		elif bool(selection.get(participant_id, false)):
			recipients.append(participant_id)
	return {
		"title": str(_manual_draft.get("title", "")),
		"content": str(_manual_draft.get("content", "")),
		"fields": fields,
		"recipients": recipients,
		"response_visibility": str(_manual_draft.get("visibility", "hidden_until_reveal")),
	}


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
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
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
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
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
	button.mouse_filter = Control.MOUSE_FILTER_PASS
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


func _new_checkbox() -> CheckBox:
	var checkbox := CheckBox.new()
	checkbox.mouse_filter = Control.MOUSE_FILTER_PASS
	checkbox.add_theme_color_override("font_color", COLOR_INK)
	checkbox.add_theme_color_override("font_hover_color", COLOR_INK)
	checkbox.add_theme_color_override("font_pressed_color", COLOR_INK)
	checkbox.add_theme_color_override("font_hover_pressed_color", COLOR_INK)
	checkbox.add_theme_color_override("font_focus_color", COLOR_INK)
	checkbox.add_theme_color_override("font_disabled_color", COLOR_MUTED)
	return checkbox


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


func _on_select_request_pressed(request_id: String) -> void:
	await app.select_request(request_id)


func _on_submit_response_pressed() -> void:
	if app.request.is_empty():
		return
	var content := {}
	var fields: Array = app.request.get("fields", [])
	for field_value: Variant in fields:
		if typeof(field_value) != TYPE_DICTIONARY:
			continue
		var field: Dictionary = field_value
		var key := str(field.get("key", ""))
		var field_type := str(field.get("type", ""))
		match field_type:
			"single_choice":
				var control := find_child("RequestField_%s" % key, true, false) as OptionButton
				if control != null and control.selected >= 0:
					content[key] = str(control.get_item_metadata(control.selected))
			"free_text":
				var control := find_child("RequestField_%s" % key, true, false) as LineEdit
				if control != null:
					content[key] = control.text
	await app.submit_response(content)


func _on_close_request_pressed() -> void:
	await app.close_request()


func _on_reveal_request_pressed() -> void:
	await app.reveal_request()


func _on_cancel_request_pressed() -> void:
	await app.cancel_request()


func _on_add_field_pressed(field_type: String) -> void:
	_capture_manual_form()
	_manual_field_serial += 1
	var label_text := "Field %d" % _manual_field_serial
	var key := "field_%d" % _manual_field_serial
	var field := {
		"type": field_type,
		"key": key,
		"label": label_text,
	}
	if field_type == "single_choice":
		field["options"] = [
			{"value": "option_a", "label": "Option A"},
			{"value": "option_b", "label": "Option B"},
		]
	else:
		field["max_length"] = 200
	var fields: Array = _manual_draft.get("fields", [])
	fields.append(field)
	_manual_draft["fields"] = fields
	_composition_error = ""
	render()


func _on_remove_field_pressed(field_index: int) -> void:
	_capture_manual_form()
	var fields: Array = _manual_draft.get("fields", [])
	if field_index >= 0 and field_index < fields.size():
		fields.remove_at(field_index)
	_manual_draft["fields"] = fields
	_composition_error = ""
	render()


func _on_add_option_pressed(field_index: int) -> void:
	_capture_manual_form()
	var fields: Array = _manual_draft.get("fields", [])
	if field_index < 0 or field_index >= fields.size():
		return
	var field: Dictionary = fields[field_index]
	var options: Array = field.get("options", [])
	var option_index := options.size() + 1
	(
		options
		. append(
			{
				"value": "option_%d" % option_index,
				"label": "Option %d" % option_index,
			}
		)
	)
	field["options"] = options
	fields[field_index] = field
	_manual_draft["fields"] = fields
	render()


func _on_remove_option_pressed(field_index: int, option_index: int) -> void:
	_capture_manual_form()
	var fields: Array = _manual_draft.get("fields", [])
	if field_index < 0 or field_index >= fields.size():
		return
	var field: Dictionary = fields[field_index]
	var options: Array = field.get("options", [])
	if option_index >= 0 and option_index < options.size():
		options.remove_at(option_index)
	field["options"] = options
	fields[field_index] = field
	_manual_draft["fields"] = fields
	render()


func _on_manual_create_pressed() -> void:
	_capture_manual_form()
	var payload := _manual_payload()
	if (payload.get("fields", []) as Array).is_empty():
		_composition_error = "Add at least one field before creating a request."
		render()
		return
	if (payload.get("recipients", []) as Array).is_empty():
		_composition_error = "Select at least one recipient."
		render()
		return
	_composition_error = ""
	await app.compose_manual_request(payload)


func _on_compose_profile_pressed(profile: Dictionary) -> void:
	if typeof(profile) != TYPE_DICTIONARY:
		return
	var profile_id := str(profile.get("profile_id", ""))
	var selection: Dictionary = _profile_recipient_selection.get(profile_id, {})
	var selected_ids: Array = []
	for member_id: String in _ordinary_member_ids():
		var toggle := (
			find_child("ProfileRecipient_%s_%s" % [profile_id, member_id], true, false) as CheckBox
		)
		var selected := (
			toggle.button_pressed if toggle != null else bool(selection.get(member_id, true))
		)
		selection[member_id] = selected
		if selected:
			selected_ids.append(member_id)
	_profile_recipient_selection[profile_id] = selection
	var host_toggle := (
		find_child("ProfileHostParticipation_%s" % profile_id, true, false) as CheckBox
	)
	if host_toggle != null and not host_toggle.disabled:
		_profile_host_choice[profile_id] = host_toggle.button_pressed
	var state := HostProfileToolkit.host_participation_state(
		profile, bool(_profile_host_choice.get(profile_id, false))
	)
	await app.compose_from_profile(profile_id, selected_ids, bool(state.checked))
