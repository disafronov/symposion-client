class_name HostProfileToolkit
extends RefCounted

## Generic host-side profile artifact loading and request composition.
## Profiles are declarative artifacts outside the wire protocol; this toolkit
## never adds a profile discriminator to the composed generic request.

const DEFAULT_PROFILE_DIRECTORY := "res://profiles"
const HOST_PARTICIPATION_MODES: Array[String] = ["optional", "required", "prohibited"]


static func load_directory(directory: String = DEFAULT_PROFILE_DIRECTORY) -> Dictionary:
	var dir := DirAccess.open(directory)
	if dir == null:
		return {
			"ok": false,
			"profiles": [],
			"message": "Bundled host profiles could not be loaded.",
		}
	var filenames: Array[String] = []
	for filename: String in dir.get_files():
		if filename.ends_with(".json"):
			filenames.append(filename)
	filenames.sort()
	var profiles: Array = []
	for filename: String in filenames:
		var loaded := load_artifact(directory.path_join(filename))
		if not loaded.ok:
			return {"ok": false, "profiles": [], "message": loaded.message}
		profiles.append(loaded.value)
	return {"ok": true, "profiles": profiles, "message": ""}


static func load_artifact(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "value": {}, "message": "Profile artifact is missing: %s" % path}
	var raw := FileAccess.get_file_as_string(path)
	var parser := JSON.new()
	if parser.parse(raw) != OK:
		return {
			"ok": false,
			"value": {},
			"message": "Profile artifact is not valid JSON: %s" % path,
		}
	return parse_profile(parser.data)


static func parse_profile(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return _invalid("The profile artifact is invalid.")
	var artifact: Dictionary = value
	var artifact_version: Variant = artifact.get("artifact_version")
	if typeof(artifact_version) != TYPE_INT and typeof(artifact_version) != TYPE_FLOAT:
		return _invalid("The profile artifact version is missing.")
	if (
		typeof(artifact_version) == TYPE_FLOAT
		and not is_equal_approx(float(artifact_version), floor(float(artifact_version)))
	):
		return _invalid("The profile artifact version is invalid.")
	if int(artifact_version) < 1:
		return _invalid("The profile artifact version is invalid.")
	var profile_value: Variant = artifact.get("profile")
	if typeof(profile_value) != TYPE_DICTIONARY:
		return _invalid("The profile artifact is missing its profile.")
	var profile: Dictionary = profile_value
	var profile_id: Variant = profile.get("profile_id")
	if typeof(profile_id) != TYPE_STRING or String(profile_id).strip_edges() == "":
		return _invalid("The profile artifact is missing its profile id.")
	var name_value: Variant = profile.get("name")
	var description_value: Variant = profile.get("description")
	if typeof(name_value) != TYPE_STRING or typeof(description_value) != TYPE_STRING:
		return _invalid("The profile artifact is missing its name or description.")
	if typeof(profile.get("builtin")) != TYPE_BOOL:
		return _invalid("The profile artifact is missing its builtin marker.")
	var template_checked := _parse_request_template(profile.get("request_template"))
	if not template_checked.ok:
		return template_checked
	var participation: Variant = profile.get("host_participation")
	if typeof(participation) != TYPE_STRING or not HOST_PARTICIPATION_MODES.has(participation):
		return _invalid("The profile host participation mode is unsupported.")
	var explanation := ""
	if profile.has("host_participation_explanation"):
		var explanation_value: Variant = profile.get("host_participation_explanation")
		if typeof(explanation_value) != TYPE_STRING:
			return _invalid("The profile host participation explanation is invalid.")
		explanation = String(explanation_value)
	var minimum_value: Variant = profile.get("minimum_recipients")
	if typeof(minimum_value) != TYPE_INT and typeof(minimum_value) != TYPE_FLOAT:
		return _invalid("The profile minimum recipients constraint is missing.")
	if (
		typeof(minimum_value) == TYPE_FLOAT
		and not is_equal_approx(float(minimum_value), floor(float(minimum_value)))
	):
		return _invalid("The profile minimum recipients constraint is invalid.")
	var minimum_recipients := int(minimum_value)
	if minimum_recipients < 1:
		return _invalid("The profile minimum recipients constraint is invalid.")
	return {
		"ok": true,
		"value":
		{
			"artifact_version": int(artifact_version),
			"profile_id": String(profile_id),
			"name": String(name_value),
			"description": String(description_value),
			"builtin": bool(profile.get("builtin")),
			"request_template": template_checked.value,
			"host_participation": String(participation),
			"host_participation_explanation": explanation,
			"minimum_recipients": minimum_recipients,
		},
		"message": "",
	}


static func _parse_request_template(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return _invalid("The profile request template is missing.")
	var template: Dictionary = value
	var title_value: Variant = template.get("title")
	var content_value: Variant = template.get("content")
	var visibility: Variant = template.get("response_visibility")
	if (
		not ContractValidate.is_valid_request_title(title_value)
		or not ContractValidate.is_valid_request_content(content_value)
		or not ContractValidate.is_valid_response_visibility(visibility)
	):
		return _invalid("The profile request template is invalid.")
	if typeof(template.get("fields")) != TYPE_ARRAY or template.get("fields").is_empty():
		return _invalid("The profile request template has no fields.")
	var fields: Array = []
	var seen_keys := {}
	for field_value: Variant in template.get("fields"):
		var checked := ContractValidate.expect_request_field(field_value)
		if not checked.ok:
			return _invalid("The profile request template has an invalid field.")
		var key := str(checked.value.get("key", ""))
		if seen_keys.has(key):
			return _invalid("The profile request template has duplicate field keys.")
		seen_keys[key] = true
		fields.append(checked.value)
	return {
		"ok": true,
		"value":
		{
			"title": String(title_value),
			"content": String(content_value),
			"fields": fields,
			"response_visibility": String(visibility),
		},
		"message": "",
	}


static func _invalid(message: String) -> Dictionary:
	return {"ok": false, "value": {}, "message": message}


## Resolves the visible host participation control state for a profile.
static func host_participation_state(profile: Dictionary, selected: bool) -> Dictionary:
	var mode := str(profile.get("host_participation", "optional"))
	var checked := selected
	var disabled := false
	match mode:
		"required":
			checked = true
			disabled = true
		"prohibited":
			checked = false
			disabled = true
		_:
			disabled = false
	return {
		"checked": checked,
		"disabled": disabled,
		"explanation": str(profile.get("host_participation_explanation", "")),
	}


## Defaults to every ordinary table member plus the host according to the
## effective host participation state.
static func default_recipient_ids(
	profile: Dictionary, table: Dictionary, host_participates: bool
) -> Array:
	var state := host_participation_state(profile, host_participates)
	var host_id := str(table.get("host_id", ""))
	var recipients: Array = []
	for member_value: Variant in table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var participant_id := str(member_value.get("participant_id", ""))
		if participant_id == "":
			continue
		if participant_id == host_id:
			if bool(state.checked):
				recipients.append(participant_id)
		else:
			recipients.append(participant_id)
	return recipients


## Composes an ordinary CreateRequestRequest payload from a loaded profile and
## explicit member selection. The host participation control is applied
## according to the profile capability and minimum recipient constraint.
static func compose_request(
	profile: Dictionary, table: Dictionary, selected_recipient_ids: Array, host_participates: bool
) -> Dictionary:
	var parsed := parse_profile(
		{
			"artifact_version": 1,
			"profile": profile,
		}
	)
	if not parsed.ok:
		return {"ok": false, "payload": {}, "message": parsed.message}
	var normalized: Dictionary = parsed.value
	var template: Dictionary = normalized.get("request_template", {})
	var visibility := str(template.get("response_visibility", ""))
	if not ContractProtocol.is_known_response_visibility(visibility):
		return {
			"ok": false,
			"payload": {},
			"message": "This profile uses a response visibility mode this client does not support.",
		}
	var host_id := str(table.get("host_id", ""))
	var member_ids := {}
	for member_value: Variant in table.get("members", []):
		if typeof(member_value) == TYPE_DICTIONARY:
			member_ids[str(member_value.get("participant_id", ""))] = true
	var state := host_participation_state(normalized, host_participates)
	var chosen := {}
	for recipient_value: Variant in selected_recipient_ids:
		var participant_id := str(recipient_value)
		if participant_id == "" or not member_ids.has(participant_id):
			return {
				"ok": false,
				"payload": {},
				"message": "A selected recipient is not a current table member.",
			}
		chosen[participant_id] = true
	if bool(state.checked) and host_id != "":
		chosen[host_id] = true
	else:
		chosen.erase(host_id)
	var recipients: Array = []
	for member_value: Variant in table.get("members", []):
		if typeof(member_value) != TYPE_DICTIONARY:
			continue
		var participant_id := str(member_value.get("participant_id", ""))
		if chosen.has(participant_id):
			recipients.append(participant_id)
	if recipients.is_empty():
		return {
			"ok": false,
			"payload": {},
			"message": "Select at least one recipient.",
		}
	var minimum := int(normalized.get("minimum_recipients", 1))
	if recipients.size() < minimum:
		return {
			"ok": false,
			"payload": {},
			"message":
			(
				"This profile requires at least %d recipients (selected %d)."
				% [minimum, recipients.size()]
			),
		}
	return {
		"ok": true,
		"payload":
		{
			"title": str(template.get("title", "")),
			"content": str(template.get("content", "")),
			"fields": template.get("fields", []).duplicate(true),
			"recipients": recipients,
			"response_visibility": visibility,
		},
		"message": "",
	}
