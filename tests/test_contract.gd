extends "res://tests/test_case.gd"

const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const ScriptedTransport = preload("res://tests/helpers/scripted_transport.gd")


func _client(fake: Object, user_id: String = "") -> ContractClient:
	var client := ContractClient.new(fake, "https://server.test/")
	if user_id != "":
		client.set_token(str(fake.session_for(user_id).get("access_token", "")))
	return client


func _join_members(fake: Object, host_id: String, table_id: String, members: Array) -> void:
	for member_id: Variant in members:
		var invite: ContractResult = (
			fake
			. api(
				"POST",
				"/api/v3/tables/%s/invitations" % table_id,
				fake.token_for(host_id),
			)
		)
		(
			fake
			. api(
				"POST",
				"/api/v3/invitations/accept",
				fake.token_for(str(member_id)),
				{"token": str(invite.data.get("token", ""))},
			)
		)


func _manual_payload(recipients: Array, visibility: String = "host_visible") -> Dictionary:
	return {
		"title": "Character sheet",
		"content": "Fill in your character form fields.",
		"fields":
		[
			{
				"type": "free_text",
				"key": "name",
				"label": "Character name",
				"max_length": 80,
			},
			{
				"type": "single_choice",
				"key": "class",
				"label": "Class",
				"options":
				[
					{"value": "warrior", "label": "Warrior"},
					{"value": "mage", "label": "Mage"},
					{"value": "rogue", "label": "Rogue"},
				],
			},
		],
		"recipients": recipients,
		"response_visibility": visibility,
	}


func test_client_full_generic_request_flow_with_rps_profile() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	var dave := _client(fake, "pt-dave")

	var protocol_result: ContractResult = await host.protocol()
	assert_true(protocol_result.ok)
	assert_eq(protocol_result.data.get("wire_version"), 3)
	assert_eq(protocol_result.data.get("contract_version"), "3.0.0")
	assert_eq(protocol_result.data.get("field_types"), ["single_choice", "free_text"])
	assert_eq(
		protocol_result.data.get("response_visibilities"),
		["hidden_until_reveal", "host_visible"],
	)
	assert_eq(fake.requests[0].url, "https://server.test/api/v3/protocol")
	assert_eq(fake.requests[0].method, "GET")
	assert_eq(fake.requests[0].token, "")

	var table_result: ContractResult = await host.create_table()
	assert_true(table_result.ok)
	assert_eq(table_result.data.get("table_id"), "tbl-1")
	assert_eq(table_result.data.get("name"), "Table")
	assert_eq(table_result.data.get("public_id"), "A7F2")
	assert_eq(table_result.data.get("host_id"), "pt-alice")
	assert_eq(table_result.data.get("members")[0].get("role"), "host")
	assert_eq(fake.requests[1].method, "POST")
	assert_eq(fake.requests[1].url, "https://server.test/api/v3/tables")
	assert_eq(fake.requests[1].token, "token-pt-alice")
	assert_null(fake.requests[1].body)

	assert_true((await host.get_table("tbl-1")).ok)
	assert_true((await host.list_invitations("tbl-1")).ok)
	var invitation_result: ContractResult = await host.create_invitation("tbl-1")
	assert_true(invitation_result.ok)
	assert_eq(invitation_result.data.get("token"), "invite-token-1")
	assert_true((await bob.accept_invitation("invite-token-1")).ok)
	assert_true((await carol.accept_invitation("invite-token-1")).ok)
	assert_eq(fake.requests[-1].body, {"token": "invite-token-1"})

	var loaded := HostProfileToolkit.load_directory()
	var profile: Dictionary = loaded.profiles[0]
	var table: Dictionary = (await host.get_table("tbl-1")).data
	var composed := HostProfileToolkit.compose_request(profile, table, ["pt-bob", "pt-carol"], true)
	assert_true(composed.ok)
	var created: ContractResult = await host.create_request("tbl-1", composed.payload)
	assert_true(created.ok)
	assert_eq(created.status, 201)
	assert_eq(created.data.get("request_id"), "req-1")
	assert_eq(created.data.get("title"), "Rock, paper, scissors")
	assert_eq(created.data.get("status"), "open")
	assert_eq(created.data.get("response_visibility"), "hidden_until_reveal")
	assert_eq(created.data.get("recipients"), ["pt-alice", "pt-bob", "pt-carol"])
	assert_eq(created.data.get("fields")[0].get("type"), "single_choice")
	assert_eq(created.data.get("fields")[0].get("key"), "choice")
	assert_false(created.data.has("game_type"))
	assert_false(created.data.has("profile_id"))
	assert_false(created.data.has("result"))
	assert_false(fake.requests[-1].body.has("profile_id"))
	assert_false(fake.requests[-1].body.has("game_type"))
	assert_eq(
		fake.requests[-1].url,
		"https://server.test/api/v3/tables/tbl-1/requests",
	)

	var host_list: ContractResult = await host.list_requests("tbl-1")
	assert_eq(host_list.data.requests.size(), 1)
	assert_eq(host_list.data.requests[0].get("recipient_ids"), ["pt-alice", "pt-bob", "pt-carol"])
	assert_false(host_list.data.requests[0].has("responses"))
	var bob_list: ContractResult = await bob.list_requests("tbl-1")
	assert_eq(bob_list.data.requests.size(), 1)
	var dave_list: ContractResult = await dave.list_requests("tbl-1")
	assert_false(dave_list.ok)
	assert_eq(dave_list.code, "not_a_member")

	var bob_choice: ContractResult = await bob.submit_response(
		"tbl-1", "req-1", {"choice": "paper"}
	)
	assert_true(bob_choice.ok)
	assert_eq(
		fake.requests[-1].body,
		{"content": {"choice": "paper"}},
	)
	assert_eq(bob_choice.data.you.responded, true)
	assert_eq(bob_choice.data.responses[1].responded, true)
	assert_eq(bob_choice.data.responses[1].content, {"choice": "paper"})
	assert_null(bob_choice.data.responses[0].content)
	assert_null(bob_choice.data.responses[2].content)
	assert_false(bob_choice.data.has("result"))
	assert_false(bob_choice.data.has("winner"))

	var bob_retry: ContractResult = await bob.submit_response("tbl-1", "req-1", {"choice": "paper"})
	assert_true(bob_retry.ok)
	var locked: ContractResult = await bob.submit_response("tbl-1", "req-1", {"choice": "rock"})
	assert_false(locked.ok)
	assert_eq(locked.status, 409)
	assert_eq(locked.reason, "response_locked")

	var host_view: ContractResult = await host.get_request("tbl-1", "req-1")
	assert_eq(host_view.data.status, "open")
	assert_eq(host_view.data.you.is_recipient, true)
	assert_eq(host_view.data.you.responded, false)
	assert_eq(host_view.data.responses[1].responded, true)
	assert_null(host_view.data.responses[1].content)
	var host_submit: ContractResult = await host.submit_response(
		"tbl-1", "req-1", {"choice": "scissors"}
	)
	assert_true(host_submit.ok)
	assert_true((await host.submit_response("tbl-1", "req-1", {"choice": "scissors"})).ok)

	var closed: ContractResult = await host.close_request("tbl-1", "req-1")
	assert_true(closed.ok)
	assert_eq(closed.data.status, "closed")
	var late_retry: ContractResult = await bob.submit_response(
		"tbl-1", "req-1", {"choice": "paper"}
	)
	assert_false(late_retry.ok)
	assert_eq(late_retry.status, 409)
	assert_eq(late_retry.reason, "request_state_invalid")
	assert_true((await host.close_request("tbl-1", "req-1")).ok)

	var revealed: ContractResult = await host.reveal_request("tbl-1", "req-1")
	assert_true(revealed.ok)
	assert_eq(revealed.data.status, "revealed")
	assert_eq(revealed.data.responses[0].content, {"choice": "scissors"})
	assert_eq(revealed.data.responses[1].content, {"choice": "paper"})
	assert_null(revealed.data.responses[2].content)
	assert_eq(revealed.data.responses[2].responded, false)
	assert_false(revealed.data.has("result"))
	assert_true((await host.reveal_request("tbl-1", "req-1")).ok)
	var close_revealed: ContractResult = await host.close_request("tbl-1", "req-1")
	assert_false(close_revealed.ok)
	assert_eq(close_revealed.reason, "request_state_invalid")
	var cancel_revealed: ContractResult = await host.cancel_request("tbl-1", "req-1")
	assert_false(cancel_revealed.ok)
	assert_eq(cancel_revealed.reason, "request_state_invalid")

	var carol_view: ContractResult = await carol.get_request("tbl-1", "req-1")
	assert_eq(carol_view.data.status, "revealed")
	assert_eq(carol_view.data.responses[1].content, {"choice": "paper"})
	assert_eq(carol_view.data.responses[0].content, {"choice": "scissors"})

	var second: ContractResult = await host.create_request("tbl-1", composed.payload)
	assert_true(second.ok)
	assert_eq(second.data.get("request_id"), "req-2")
	assert_eq(second.data.get("status"), "open")
	assert_eq(second.data.responses[0].responded, false)
	var requests_after: ContractResult = await host.list_requests("tbl-1")
	assert_eq(requests_after.data.requests.size(), 2)
	assert_eq(requests_after.data.requests[0].get("request_id"), "req-1")
	assert_eq(requests_after.data.requests[0].get("status"), "revealed")
	assert_eq(requests_after.data.requests[1].get("request_id"), "req-2")
	assert_eq(requests_after.data.requests[1].get("status"), "open")


func test_host_recipient_observer_visibility_and_cancellation() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	await host.create_table()
	_join_members(fake, "pt-alice", "tbl-1", ["pt-bob", "pt-carol"])

	var hidden_payload := _manual_payload(["pt-bob", "pt-carol"], "hidden_until_reveal")
	var hidden: ContractResult = await host.create_request("tbl-1", hidden_payload)
	assert_true(hidden.ok)
	var hidden_id := str(hidden.data.request_id)
	var host_observer: ContractResult = await host.get_request("tbl-1", hidden_id)
	assert_eq(host_observer.data.you.is_recipient, false)
	assert_eq(host_observer.data.you.participant_id, "pt-alice")
	var host_submit: ContractResult = await host.submit_response(
		"tbl-1", hidden_id, {"name": "Alice", "class": "mage"}
	)
	assert_false(host_submit.ok)
	assert_eq(host_submit.status, 403)
	assert_eq(host_submit.code, "not_a_recipient")
	var bob_submit: ContractResult = await bob.submit_response(
		"tbl-1", hidden_id, {"name": "Bob", "class": "rogue"}
	)
	assert_true(bob_submit.ok)
	var hidden_host_view: ContractResult = await host.get_request("tbl-1", hidden_id)
	assert_eq(hidden_host_view.data.responses[0].responded, true)
	assert_null(hidden_host_view.data.responses[0].content)
	var hidden_carol_view: ContractResult = await carol.get_request("tbl-1", hidden_id)
	assert_eq(hidden_carol_view.data.responses[0].responded, true)
	assert_null(hidden_carol_view.data.responses[0].content)
	var revealed: ContractResult = await host.reveal_request("tbl-1", hidden_id)
	assert_true(revealed.ok)
	assert_eq(revealed.data.status, "revealed")
	assert_eq(
		revealed.data.responses[0].content,
		{"name": "Bob", "class": "rogue"},
	)

	var host_visible_payload := _manual_payload(["pt-bob", "pt-carol"], "host_visible")
	var visible: ContractResult = await host.create_request("tbl-1", host_visible_payload)
	assert_true(visible.ok)
	var visible_id := str(visible.data.request_id)
	assert_true(
		(await bob.submit_response("tbl-1", visible_id, {"name": "Bob", "class": "warrior"})).ok
	)
	var host_visible_view: ContractResult = await host.get_request("tbl-1", visible_id)
	assert_eq(
		host_visible_view.data.responses[0].content,
		{"name": "Bob", "class": "warrior"},
	)
	var carol_visible_view: ContractResult = await carol.get_request("tbl-1", visible_id)
	assert_null(carol_visible_view.data.responses[0].content)
	assert_false(carol_visible_view.data.you.responded)

	var cancelled: ContractResult = await host.cancel_request("tbl-1", visible_id)
	assert_true(cancelled.ok)
	assert_eq(cancelled.data.status, "cancelled")
	assert_eq(
		cancelled.data.responses[0].content,
		{"name": "Bob", "class": "warrior"},
	)
	var carol_after_cancel: ContractResult = await carol.get_request("tbl-1", visible_id)
	assert_null(carol_after_cancel.data.responses[0].content)
	var bob_after_cancel: ContractResult = await bob.get_request("tbl-1", visible_id)
	assert_eq(
		bob_after_cancel.data.responses[0].content,
		{"name": "Bob", "class": "warrior"},
	)
	var late_response: ContractResult = await carol.submit_response(
		"tbl-1", visible_id, {"name": "Carol", "class": "mage"}
	)
	assert_false(late_response.ok)
	assert_eq(late_response.reason, "request_state_invalid")
	assert_true((await host.cancel_request("tbl-1", visible_id)).ok)
	var reveal_cancelled: ContractResult = await host.reveal_request("tbl-1", visible_id)
	assert_false(reveal_cancelled.ok)
	assert_eq(reveal_cancelled.reason, "request_state_invalid")

	var hidden_cancel_payload := _manual_payload(["pt-bob", "pt-carol"], "hidden_until_reveal")
	var hidden_cancel: ContractResult = await host.create_request("tbl-1", hidden_cancel_payload)
	assert_true(hidden_cancel.ok)
	var hidden_cancel_id := str(hidden_cancel.data.request_id)
	assert_true(
		(await bob.submit_response("tbl-1", hidden_cancel_id, {"name": "Bob", "class": "rogue"})).ok
	)
	assert_true((await host.cancel_request("tbl-1", hidden_cancel_id)).ok)
	var hidden_cancelled_host: ContractResult = await host.get_request("tbl-1", hidden_cancel_id)
	assert_null(hidden_cancelled_host.data.responses[0].content)
	var hidden_cancelled_bob: ContractResult = await bob.get_request("tbl-1", hidden_cancel_id)
	assert_eq(
		hidden_cancelled_bob.data.responses[0].content,
		{"name": "Bob", "class": "rogue"},
	)


func test_manual_request_validation_and_free_text() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	await host.create_table()
	_join_members(fake, "pt-alice", "tbl-1", ["pt-bob", "pt-carol"])

	var payload := _manual_payload(["pt-bob", "pt-carol"], "host_visible")
	var created: ContractResult = await host.create_request("tbl-1", payload)
	assert_true(created.ok)
	var request_id := str(created.data.request_id)
	var invalid_missing: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "Bob"}
	)
	assert_false(invalid_missing.ok)
	assert_eq(invalid_missing.status, 400)
	assert_eq(invalid_missing.code, "invalid_request")
	var invalid_extra: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "Bob", "class": "rogue", "extra": "x"}
	)
	assert_false(invalid_extra.ok)
	assert_eq(invalid_extra.status, 400)
	var invalid_option: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "Bob", "class": "bard"}
	)
	assert_false(invalid_option.ok)
	var invalid_long: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "x".repeat(81), "class": "rogue"}
	)
	assert_false(invalid_long.ok)
	var invalid_empty_text: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "", "class": "rogue"}
	)
	assert_false(invalid_empty_text.ok)
	var valid: ContractResult = await bob.submit_response(
		"tbl-1", request_id, {"name": "Bob", "class": "rogue"}
	)
	assert_true(valid.ok)
	assert_eq(valid.data.responses[0].content, {"name": "Bob", "class": "rogue"})

	var created_again: ContractResult = await host.create_request("tbl-1", payload)
	assert_true(created_again.ok)
	assert_eq(created_again.data.get("request_id"), "req-2")

	var bad_payloads := [
		_manual_payload(["pt-bob"]),
		_manual_payload(["pt-bob", "pt-bob"]),
		_manual_payload(["pt-dave"]),
		_manual_payload(["pt-bob"], "unknown_mode"),
	]
	bad_payloads[0]["title"] = ""
	bad_payloads[1]["fields"] = []
	bad_payloads[2]["fields"][0]["key"] = "Bad-Key"
	bad_payloads[3]["fields"][1]["options"] = [
		{"value": "warrior", "label": "Warrior"},
		{"value": "warrior", "label": "Again"},
	]
	var fields_ok_payload := _manual_payload(["pt-bob"], "host_visible")
	fields_ok_payload["fields"][0]["max_length"] = 0
	bad_payloads.append(fields_ok_payload)
	for bad: Dictionary in bad_payloads:
		var result: ContractResult = await host.create_request("tbl-1", bad)
		assert_false(result.ok)
		assert_eq(result.status, 400, "invalid payload should be rejected")

	var non_host = await bob.create_request("tbl-1", payload)
	assert_false(non_host.ok)
	assert_eq(non_host.status, 403)
	assert_eq(non_host.code, "not_host")
	await host.close_table("tbl-1")
	var closed: ContractResult = await host.create_request("tbl-1", payload)
	assert_false(closed.ok)
	assert_eq(closed.status, 409)
	assert_eq(closed.reason, "table_closed")


func test_table_name_validation_and_rename() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var member := _client(fake, "pt-bob")
	var created: ContractResult = await host.create_table()
	assert_true(created.ok)
	assert_eq(created.data.name, "Table")
	assert_eq(created.data.public_id, "A7F2")
	for invalid: Variant in ["", " ", " Table", "Table ", "a".repeat(65), "bad\tname", 42]:
		assert_false(ContractValidate.is_valid_table_name(invalid))
	for valid: Variant in ["A", "Table", "Friday Games", "a".repeat(64)]:
		assert_true(ContractValidate.is_valid_table_name(valid))

	var renamed: ContractResult = await host.rename_table("tbl-1", "Friday Games")
	assert_true(renamed.ok)
	assert_eq(renamed.data.name, "Friday Games")
	assert_eq(renamed.data.public_id, "A7F2")
	assert_eq(fake.requests[-1].method, "POST")
	assert_eq(fake.requests[-1].url, "https://server.test/api/v3/tables/tbl-1/rename")
	assert_eq(fake.requests[-1].body, {"name": "Friday Games"})
	assert_true((await host.rename_table("tbl-1", "Friday Games")).ok)

	var invalid_name: ContractResult = await host.rename_table("tbl-1", " Friday Games")
	assert_false(invalid_name.ok)
	assert_eq(invalid_name.status, 400)
	assert_eq(invalid_name.code, "invalid_request")

	var invitation: ContractResult = await host.create_invitation("tbl-1")
	assert_true(invitation.ok)
	assert_true((await member.accept_invitation(str(invitation.data.token))).ok)
	var member_view: ContractResult = await member.get_table("tbl-1")
	assert_eq(member_view.data.name, "Friday Games")
	assert_eq(member_view.data.public_id, "A7F2")
	var non_host: ContractResult = await member.rename_table("tbl-1", "Other")
	assert_false(non_host.ok)
	assert_eq(non_host.status, 403)
	assert_eq(non_host.code, "not_host")

	var anonymous := ContractClient.new(fake, "https://server.test")
	var unauthenticated: ContractResult = await anonymous.rename_table("tbl-1", "Other")
	assert_eq(unauthenticated.status, 401)
	var missing: ContractResult = await host.rename_table("tbl-missing", "Other")
	assert_eq(missing.status, 404)
	var outsider := _client(fake, "pt-dave")
	var not_member: ContractResult = await outsider.rename_table("tbl-1", "Other")
	assert_eq(not_member.status, 403)
	assert_eq(not_member.code, "not_a_member")

	await host.close_table("tbl-1")
	var closed: ContractResult = await host.rename_table("tbl-1", "Other")
	assert_false(closed.ok)
	assert_eq(closed.status, 409)
	assert_eq(closed.reason, "table_closed")


func test_client_encodes_path_identifiers() -> void:
	var transport = ScriptedTransport.new()
	transport.handler = func(
		_method: String, url: String, _body: Variant, _token: String
	) -> ContractResult:
		if url.contains("/requests/"):
			return (
				ContractResult
				. success(
					200,
					{
						"request_id": "r/1",
						"table_id": "a/b",
						"title": "Question",
						"content": "Choose one.",
						"fields":
						[
							{
								"type": "single_choice",
								"key": "choice",
								"label": "Choice",
								"options":
								[
									{"value": "yes", "label": "Yes"},
									{"value": "no", "label": "No"},
								],
							}
						],
						"recipients": ["pt-alice"],
						"response_visibility": "hidden_until_reveal",
						"status": "open",
						"you":
						{
							"participant_id": "pt-alice",
							"is_recipient": true,
							"responded": false,
						},
						"responses":
						[{"participant_id": "pt-alice", "responded": false, "content": null}],
					}
				)
			)
		return (
			ContractResult
			. success(
				200,
				{
					"table_id": "a/b",
					"name": "Table",
					"public_id": "A7F2",
					"status": "open",
					"host_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "host"}],
				}
			)
		)
	var client := ContractClient.new(transport, "https://server.test")
	await client.get_table("a/b")
	await client.get_request("a/b", "r/1")
	assert_eq(transport.requests[0].url, "https://server.test/api/v3/tables/a%2Fb")
	assert_eq(
		transport.requests[1].url,
		"https://server.test/api/v3/tables/a%2Fb/requests/r%2F1",
	)


func test_client_maps_contract_errors() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	await host.create_table()
	_join_members(fake, "pt-alice", "tbl-1", ["pt-bob", "pt-carol"])
	var payload := _manual_payload(["pt-bob"])
	await host.create_request("tbl-1", payload)

	var carol = _client(fake, "pt-carol")
	var non_recipient: ContractResult = await carol.get_request("tbl-1", "req-1")
	assert_false(non_recipient.ok)
	assert_eq(non_recipient.status, 403)
	assert_eq(non_recipient.code, "not_a_recipient")
	var host_not_recipient: ContractResult = await host.submit_response(
		"tbl-1", "req-1", {"name": "Alice", "class": "mage"}
	)
	assert_false(host_not_recipient.ok)
	assert_eq(host_not_recipient.status, 403)
	assert_eq(host_not_recipient.code, "not_a_recipient")
	var missing: ContractResult = await host.get_table("tbl-missing")
	assert_eq(missing.status, 404)
	assert_eq(missing.code, "not_found")
	var missing_request: ContractResult = await host.get_request("tbl-1", "req-missing")
	assert_eq(missing_request.status, 404)
	var invalid: ContractResult = await bob.submit_response("tbl-1", "req-1", {})
	assert_eq(invalid.status, 400)
	assert_eq(invalid.code, "invalid_request")
	var anonymous := ContractClient.new(fake, "https://server.test")
	var unauthorized: ContractResult = await anonymous.get_table("tbl-1")
	assert_eq(unauthorized.status, 401)
	assert_eq(unauthorized.code, "unauthenticated")


func test_client_rejects_malformed_responses() -> void:
	var transport = ScriptedTransport.new()
	transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.success(200, {"wire_version": 3, "contract_version": "3.0.0"})
	var client := ContractClient.new(transport, "https://server.test")
	var result: ContractResult = await client.protocol()
	assert_false(result.ok)
	assert_eq(result.code, "invalid_response")

	transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.failure(0, "network_error", "Unable to reach the Symposion server.")
	var offline: ContractResult = await client.create_table()
	assert_false(offline.ok)
	assert_eq(offline.status, 0)
	assert_eq(offline.code, "network_error")


func test_validators_validate_v3_and_tolerate_future_fields() -> void:
	var table := (
		ContractValidate
		. expect_table_view(
			{
				"table_id": "tbl-1",
				"name": "Friday Games",
				"public_id": "A7F2",
				"status": "open",
				"host_id": "pt-alice",
				"members":
				[
					{
						"participant_id": "pt-alice",
						"role": "host",
						"display_name": "Alice Wonder",
						"username": "alice_w",
						"extra": true,
					},
					{"participant_id": "pt-bob", "role": "member", "display_name": "Bob"},
					{"participant_id": "pt-carol", "role": "member", "username": null},
					{"participant_id": "pt-dave", "role": "member"},
				],
				"future_field": {"nested": true},
			}
		)
	)
	assert_true(table.ok)
	assert_eq(table.value.name, "Friday Games")
	assert_eq(table.value.host_id, "pt-alice")
	assert_eq(table.value.members[0].get("display_name"), "Alice Wonder")
	assert_eq(table.value.members[0].get("username"), "alice_w")
	assert_eq(table.value.members[1].get("display_name"), "Bob")
	assert_false(table.value.members[1].has("username"))
	assert_eq(table.value.members[2].get("username"), null)
	assert_false(table.value.members[2].has("display_name"))
	assert_eq(table.value.members[3], {"participant_id": "pt-dave", "role": "member"})
	assert_eq(table.value.members[0].get("role"), "host")
	assert_false(table.value.has("future_field"))
	assert_false(table.value.has("current_game_id"))
	assert_false(
		(
			ContractValidate
			. expect_table_view(
				{
					"table_id": "tbl-1",
					"name": "Table",
					"public_id": "A7F2",
					"status": "open",
					"host_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "organizer"}],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_table_view(
				{
					"table_id": "tbl-1",
					"name": "Table",
					"public_id": "A7F2",
					"status": "open",
					"members": [{"participant_id": "pt-alice", "role": "host"}],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_table_view(
				{
					"table_id": "tbl-1",
					"name": "Table",
					"public_id": "A7F2",
					"status": "open",
					"host_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "host", "display_name": 42}],
				}
			)
			. ok
		)
	)

	var protocol := (
		ContractValidate
		. expect_protocol_info(
			{
				"wire_version": 3.0,
				"contract_version": "3.0.0",
				"field_types": ["single_choice", "free_text"],
				"response_visibilities": ["hidden_until_reveal", "host_visible"],
				"future": true,
			}
		)
	)
	assert_true(protocol.ok)
	assert_eq(protocol.value.wire_version, 3)
	assert_false(
		(
			ContractValidate
			. expect_protocol_info(
				{"wire_version": 3, "contract_version": "3.0.0", "field_types": []}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_protocol_info(
				{
					"wire_version": 3,
					"contract_version": "3.0.0",
					"field_types": ["Bad-Type"],
					"response_visibilities": ["hidden_until_reveal"],
				}
			)
			. ok
		)
	)

	var fields_checked := (
		ContractValidate
		. expect_request_field(
			{
				"type": "single_choice",
				"key": "choice",
				"label": "Choose",
				"options":
				[
					{"value": "rock", "label": "Rock"},
					{"value": "paper", "label": "Paper"},
				],
				"future": true,
			}
		)
	)
	assert_true(fields_checked.ok)
	assert_eq(fields_checked.value.options.size(), 2)
	assert_false(ContractValidate.expect_request_field({"type": "free_text"}).ok)
	assert_false(
		(
			ContractValidate
			. expect_request_field(
				{
					"type": "free_text",
					"key": "note",
					"label": "Note",
					"max_length": 0,
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_request_field(
				{
					"type": "single_choice",
					"key": "choice",
					"label": "Choose",
					"options": [{"value": "rock", "label": "Rock"}],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_request_field(
				{
					"type": "single_choice",
					"key": "choice",
					"label": "Choose",
					"options":
					[
						{"value": "rock", "label": "Rock"},
						{"value": "rock", "label": "Again"},
					],
				}
			)
			. ok
		)
	)
	var future_field := (
		ContractValidate
		. expect_request_field(
			{
				"type": "future_composite",
				"key": "sheet",
				"label": "Sheet",
				"nested": {"extra": true},
			}
		)
	)
	assert_true(future_field.ok)
	assert_eq(future_field.value.type, "future_composite")
	assert_eq(future_field.value.key, "sheet")
	assert_false(future_field.value.has("nested"))

	var request_view := (
		ContractValidate
		. expect_request_view(
			{
				"request_id": "req-1",
				"table_id": "tbl-1",
				"title": "Question",
				"content": "Choose one.",
				"fields":
				[
					{
						"type": "single_choice",
						"key": "choice",
						"label": "Choice",
						"options":
						[
							{"value": "yes", "label": "Yes"},
							{"value": "no", "label": "No"},
						],
					},
					{
						"type": "free_text",
						"key": "note",
						"label": "Note",
						"max_length": 100,
					},
					{"type": "future_type", "key": "future", "label": "Future"},
				],
				"recipients": ["pt-alice", "pt-bob"],
				"response_visibility": "future_visibility",
				"status": "revealed",
				"you":
				{
					"participant_id": "pt-alice",
					"is_recipient": true,
					"responded": true,
				},
				"responses":
				[
					{
						"participant_id": "pt-alice",
						"responded": true,
						"content": {"choice": "yes", "note": "Hello", "future": {"x": 1}},
					},
					{"participant_id": "pt-bob", "responded": false, "content": null},
				],
				"result": {"winner": "pt-alice"},
				"future": true,
			}
		)
	)
	assert_true(request_view.ok)
	assert_eq(request_view.value.fields.size(), 3)
	assert_eq(request_view.value.fields[2].type, "future_type")
	assert_false(request_view.value.has("result"))
	assert_false(request_view.value.has("future"))
	assert_false(
		ContractProtocol.is_known_response_visibility(str(request_view.value.response_visibility))
	)
	var malformed_examples: Array[Variant] = [
		{"request_id": "req-1"},
		{
			"request_id": "req-1",
			"table_id": "tbl-1",
			"title": "Question",
			"content": "Choose one.",
			"fields":
			[
				{"type": "free_text", "key": "note", "label": "Note", "max_length": 10},
				{"type": "free_text", "key": "note", "label": "Again", "max_length": 10},
			],
			"recipients": ["pt-alice"],
			"response_visibility": "host_visible",
			"status": "open",
			"you":
			{
				"participant_id": "pt-alice",
				"is_recipient": true,
				"responded": false,
			},
			"responses": [{"participant_id": "pt-alice", "responded": false, "content": null}],
		},
		{
			"request_id": "req-1",
			"table_id": "tbl-1",
			"title": "Question",
			"content": "Choose one.",
			"fields": [{"type": "free_text", "key": "note", "label": "Note", "max_length": 10}],
			"recipients": ["pt-alice"],
			"response_visibility": "host_visible",
			"status": "future_status",
			"you":
			{
				"participant_id": "pt-alice",
				"is_recipient": true,
				"responded": false,
			},
			"responses": [{"participant_id": "pt-alice", "responded": false, "content": null}],
		},
	]
	for malformed: Variant in malformed_examples:
		assert_false(ContractValidate.expect_request_view(malformed).ok)

	var request_list := (
		ContractValidate
		. expect_request_list(
			{
				"requests":
				[
					{
						"request_id": "req-1",
						"table_id": "tbl-1",
						"title": "Question",
						"status": "open",
						"response_visibility": "hidden_until_reveal",
						"recipient_ids": ["pt-alice"],
						"future": true,
					}
				],
				"future": true,
			}
		)
	)
	assert_true(request_list.ok)
	assert_eq(request_list.value.requests[0].request_id, "req-1")
	assert_false(ContractValidate.expect_request_list({"requests": "bad"}).ok)
	assert_false(ContractValidate.expect_invitation({"invitation_id": "inv-1"}).ok)


func test_http_error_envelope_parsing() -> void:
	var conflict := (
		HttpRequestTransport
		. _failure_from_envelope(
			409,
			{
				"error":
				{
					"code": "conflict",
					"message": "A different response is already locked in.",
					"details": {"reason": "response_locked"},
				},
			},
		)
	)
	assert_eq(conflict.status, 409)
	assert_eq(conflict.code, "conflict")
	assert_eq(conflict.reason, "response_locked")
	assert_eq(conflict.message, "A different response is already locked in.")

	var unknown_conflict := (
		HttpRequestTransport
		. _failure_from_envelope(
			409,
			{
				"error":
				{
					"code": "conflict",
					"message": "A future conflict happened.",
					"details": {"reason": "future_reason", "extra": true},
				},
			},
		)
	)
	assert_eq(unknown_conflict.code, "conflict")
	assert_eq(unknown_conflict.reason, "future_reason")
	assert_eq(
		ContractProtocol.conflict_message(unknown_conflict.reason, unknown_conflict.message),
		"A future conflict happened.",
	)
	var unknown_code := HttpRequestTransport._failure_from_envelope(
		400, {"error": {"code": "future_error", "message": "A future error happened."}}
	)
	assert_eq(unknown_code.status, 400)
	assert_eq(unknown_code.code, "future_error")
	assert_eq(unknown_code.message, "A future error happened.")
	var gateway := HttpRequestTransport._failure_from_envelope(502, null)
	assert_eq(gateway.status, 502)
	assert_eq(gateway.code, "http_error")
	var unauthorized := HttpRequestTransport._failure_from_envelope(401, null)
	assert_eq(unauthorized.code, "unauthenticated")


func test_table_authority_membership_and_closure() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	await host.create_table()
	_join_members(fake, "pt-alice", "tbl-1", ["pt-bob", "pt-carol"])
	var payload := _manual_payload(["pt-bob", "pt-carol"])
	await host.create_request("tbl-1", payload)
	await host.create_request("tbl-1", payload)
	await host.reveal_request("tbl-1", "req-1")

	var removed: ContractResult = await bob.remove_member("tbl-1", "pt-bob")
	assert_true(removed.ok)
	assert_eq(removed.status, 204)
	assert_eq(fake.requests[-1].method, "DELETE")
	assert_eq(fake.requests[-1].url, "https://server.test/api/v3/tables/tbl-1/members/pt-bob")
	assert_eq(fake.requests[-1].token, "token-pt-bob")
	assert_null(fake.requests[-1].body)
	var former_member: ContractResult = await bob.get_table("tbl-1")
	assert_false(former_member.ok)
	assert_eq(former_member.status, 403)
	assert_eq(former_member.code, "not_a_member")
	var departed_list: ContractResult = await bob.list_requests("tbl-1")
	assert_false(departed_list.ok)
	assert_eq(departed_list.status, 403)

	var host_leave: ContractResult = await host.remove_member("tbl-1", "pt-alice")
	assert_false(host_leave.ok)
	assert_eq(host_leave.status, 409)
	assert_eq(host_leave.reason, "host_must_close")
	assert_eq(
		ContractProtocol.conflict_message(host_leave.reason, host_leave.message),
		"The host must close the table instead of leaving.",
	)
	var remove_other: ContractResult = await carol.remove_member("tbl-1", "pt-alice")
	assert_false(remove_other.ok)
	assert_eq(remove_other.status, 403)
	assert_eq(remove_other.code, "not_host")
	var remove_missing: ContractResult = await host.remove_member("tbl-1", "pt-dave")
	assert_eq(remove_missing.status, 404)

	var closed: ContractResult = await host.close_table("tbl-1")
	assert_true(closed.ok)
	assert_eq(closed.data.get("status"), "closed")
	assert_eq(closed.data.get("host_id"), "pt-alice")
	assert_eq(closed.data.get("members").size(), 2)
	assert_eq(fake.requests[-1].method, "POST")
	assert_eq(fake.requests[-1].url, "https://server.test/api/v3/tables/tbl-1/close")
	assert_true((await host.close_table("tbl-1")).ok)

	var history_revealed: ContractResult = await carol.get_request("tbl-1", "req-1")
	assert_true(history_revealed.ok)
	assert_eq(history_revealed.data.status, "revealed")
	var history_cancelled: ContractResult = await carol.get_request("tbl-1", "req-2")
	assert_true(history_cancelled.ok)
	assert_eq(history_cancelled.data.status, "cancelled")
	var history_list: ContractResult = await carol.list_requests("tbl-1")
	assert_true(history_list.ok)
	assert_eq(history_list.data.requests.size(), 2)
	assert_eq(history_list.data.requests[1].get("status"), "cancelled")
	var close_request_closed_table: ContractResult = await host.close_request("tbl-1", "req-2")
	assert_false(close_request_closed_table.ok)
	assert_eq(close_request_closed_table.reason, "table_closed")
	var closed_leave: ContractResult = await carol.remove_member("tbl-1", "pt-carol")
	assert_false(closed_leave.ok)
	assert_eq(closed_leave.status, 409)
	assert_eq(closed_leave.reason, "table_closed")
	var closed_invite: ContractResult = await bob.accept_invitation("invite-token-1")
	assert_false(closed_invite.ok)
	assert_eq(closed_invite.status, 409)
	assert_eq(closed_invite.reason, "table_closed")


func test_client_encodes_member_removal_path_and_delete_method() -> void:
	var transport = ScriptedTransport.new()
	transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.success(204, {})
	var client := ContractClient.new(transport, "https://server.test")
	client.set_token("token-1")
	var result: ContractResult = await client.remove_member("a/b", "p/t")
	assert_true(result.ok)
	assert_eq(result.status, 204)
	assert_eq(transport.requests[0].method, "DELETE")
	assert_eq(transport.requests[0].url, "https://server.test/api/v3/tables/a%2Fb/members/p%2Ft")
	assert_eq(transport.requests[0].token, "token-1")
	assert_null(transport.requests[0].body)


func test_client_lists_my_open_tables_in_creation_order() -> void:
	var fake = FakeContract.new()
	var host := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var dave := _client(fake, "pt-dave")

	var empty_result: ContractResult = await host.list_tables()
	assert_true(empty_result.ok)
	assert_eq(empty_result.data.get("tables"), [])
	assert_eq(fake.requests[-1].method, "GET")
	assert_eq(fake.requests[-1].url, "https://server.test/api/v3/tables")
	assert_eq(fake.requests[-1].token, "token-pt-alice")
	assert_null(fake.requests[-1].body)

	var first: ContractResult = await host.create_table()
	var second: ContractResult = await host.create_table()
	var first_id := str(first.data.get("table_id", ""))
	var second_id := str(second.data.get("table_id", ""))
	var first_invite: ContractResult = await host.create_invitation(first_id)
	assert_true((await bob.accept_invitation(str(first_invite.data.token))).ok)

	var host_list: ContractResult = await host.list_tables()
	assert_true(host_list.ok)
	assert_eq(host_list.data.tables.size(), 2)
	assert_eq(host_list.data.tables[0].get("table_id"), first_id)
	assert_eq(host_list.data.tables[0].get("name"), "Table")
	assert_eq(host_list.data.tables[0].get("public_id"), "A7F2")
	assert_eq(host_list.data.tables[0].get("status"), "open")
	assert_eq(host_list.data.tables[0].get("host_id"), "pt-alice")
	assert_eq(host_list.data.tables[1].get("table_id"), second_id)
	assert_eq(host_list.data.tables[1].get("public_id"), "B8C3")

	var bob_list: ContractResult = await bob.list_tables()
	assert_true(bob_list.ok)
	assert_eq(bob_list.data.tables.size(), 1)
	assert_eq(bob_list.data.tables[0].get("table_id"), first_id)
	assert_eq(bob_list.data.tables[0].get("members").size(), 2)
	assert_eq((await dave.list_tables()).data.get("tables"), [])

	var anonymous := ContractClient.new(fake, "https://server.test")
	var unauthorized: ContractResult = await anonymous.list_tables()
	assert_false(unauthorized.ok)
	assert_eq(unauthorized.status, 401)
	assert_eq(unauthorized.code, "unauthenticated")

	var closed: ContractResult = await host.close_table(first_id)
	assert_true(closed.ok)
	var after_close: ContractResult = await host.list_tables()
	assert_eq(after_close.data.tables.size(), 1)
	assert_eq(after_close.data.tables[0].get("table_id"), second_id)
	assert_eq((await bob.list_tables()).data.get("tables"), [])

	var second_invite: ContractResult = await host.create_invitation(second_id)
	assert_true((await bob.accept_invitation(str(second_invite.data.token))).ok)
	assert_eq((await bob.list_tables()).data.tables.size(), 1)
	assert_true((await bob.remove_member(second_id, "pt-bob")).ok)
	assert_eq((await bob.list_tables()).data.get("tables"), [])


func test_table_list_validation_and_malformed_responses() -> void:
	var table := {
		"table_id": "tbl-1",
		"name": "Friday Games",
		"public_id": "A7F2",
		"status": "open",
		"host_id": "pt-alice",
		"members": [{"participant_id": "pt-alice", "role": "host"}],
		"future_field": true,
	}
	var validated := ContractValidate.expect_table_list({"tables": [table], "future": true})
	assert_true(validated.ok)
	assert_eq(validated.value.tables.size(), 1)
	assert_eq(validated.value.tables[0].get("name"), "Friday Games")
	assert_false(validated.value.tables[0].has("future_field"))
	assert_eq(ContractValidate.expect_table_list({"tables": []}).value.tables, [])
	assert_false(ContractValidate.expect_table_list({}).ok)
	assert_false(ContractValidate.expect_table_list({"tables": "bad"}).ok)
	assert_false(ContractValidate.expect_table_list([]).ok)
	assert_false(ContractValidate.expect_table_list({"tables": [{"table_id": "tbl-1"}]}).ok)

	var transport = ScriptedTransport.new()
	transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.success(200, {"tables": [table]})
	var client := ContractClient.new(transport, "https://server.test")
	client.set_token("token-1")
	var listed: ContractResult = await client.list_tables()
	assert_true(listed.ok)
	assert_eq(listed.data.tables.size(), 1)
	assert_eq(transport.requests[0].method, "GET")
	assert_eq(transport.requests[0].url, "https://server.test/api/v3/tables")
	assert_eq(transport.requests[0].token, "token-1")
	assert_null(transport.requests[0].body)

	transport.handler = func(
		_method: String, _url: String, _body: Variant, _token: String
	) -> ContractResult:
		return ContractResult.success(200, {"tables": [{"table_id": "tbl-1"}]})
	var malformed: ContractResult = await client.list_tables()
	assert_false(malformed.ok)
	assert_eq(malformed.code, "invalid_response")


func test_http_transport_supports_delete_and_no_content() -> void:
	assert_eq(HttpRequestTransport._method_code("DELETE"), HTTPClient.METHOD_DELETE)
	assert_eq(HttpRequestTransport._method_code("POST"), HTTPClient.METHOD_POST)
	assert_eq(HttpRequestTransport._method_code("GET"), HTTPClient.METHOD_GET)
	var no_content := HttpRequestTransport._result_from_response(204, "")
	assert_true(no_content.ok)
	assert_eq(no_content.status, 204)
	assert_eq(no_content.data, {})
	var ok_json := HttpRequestTransport._result_from_response(200, '{"status":"closed"}')
	assert_true(ok_json.ok)
	assert_eq(ok_json.data.get("status"), "closed")
	var empty_ok := HttpRequestTransport._result_from_response(200, "")
	assert_false(empty_ok.ok)
	assert_eq(empty_ok.code, "invalid_response")
	var conflict := (
		HttpRequestTransport
		. _result_from_response(
			409,
			(
				'{"error":{"code":"conflict","message":"closed",'
				+ '"details":{"reason":"table_closed"}}}'
			),
		)
	)
	assert_false(conflict.ok)
	assert_eq(conflict.status, 409)
	assert_eq(conflict.reason, "table_closed")
