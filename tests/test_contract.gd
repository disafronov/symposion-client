extends "res://tests/test_case.gd"

const FakeContract = preload("res://tests/helpers/fake_contract.gd")
const ScriptedTransport = preload("res://tests/helpers/scripted_transport.gd")


func _client(fake: Object, user_id: String = "") -> ContractClient:
	var client := ContractClient.new(fake, "https://server.test/")
	if user_id != "":
		client.set_token(str(fake.session_for(user_id).get("access_token", "")))
	return client


func test_client_full_three_player_reveal_flow() -> void:
	var fake = FakeContract.new()
	var alice := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")

	var protocol_result: ContractResult = await alice.protocol()
	assert_true(protocol_result.ok)
	assert_eq(protocol_result.data.get("wire_version"), 1)
	assert_eq(protocol_result.data.get("contract_version"), "1.1.0")
	assert_eq(fake.requests[0].url, "https://server.test/v1/protocol")
	assert_eq(fake.requests[0].method, "GET")
	assert_eq(fake.requests[0].token, "")

	var table_result: ContractResult = await alice.create_table()
	assert_true(table_result.ok)
	assert_eq(table_result.data.get("table_id"), "tbl-1")
	assert_eq(table_result.data.get("name"), "Table")
	assert_eq(table_result.data.get("public_id"), "A7F2")
	assert_eq(fake.requests[1].method, "POST")
	assert_eq(fake.requests[1].url, "https://server.test/v1/tables")
	assert_eq(fake.requests[1].token, "token-pt-alice")
	assert_null(fake.requests[1].body)

	assert_true((await alice.get_table("tbl-1")).ok)
	assert_true((await alice.list_invitations("tbl-1")).ok)
	var invitation_result: ContractResult = await alice.create_invitation("tbl-1")
	assert_true(invitation_result.ok)
	assert_eq(invitation_result.data.get("token"), "invite-token-1")

	assert_true((await bob.accept_invitation("invite-token-1")).ok)
	assert_true((await carol.accept_invitation("invite-token-1")).ok)
	assert_eq(fake.requests[-1].body, {"token": "invite-token-1"})

	var game_result: ContractResult = await alice.create_game("tbl-1", "rock_paper_scissors")
	assert_true(game_result.ok)
	assert_eq(game_result.data.get("status"), "open")
	assert_eq(game_result.data.get("game_type"), "rock_paper_scissors")
	assert_eq(game_result.data.get("you").get("role"), "observer")
	assert_eq(fake.requests[-1].body, {"game_type": "rock_paper_scissors"})

	assert_eq((await alice.join_game("tbl-1", "game-1")).data.you.role, "player")
	assert_eq((await bob.join_game("tbl-1", "game-1")).data.you.role, "player")
	assert_eq((await carol.join_game("tbl-1", "game-1")).data.you.role, "player")
	assert_eq((await alice.get_game("tbl-1", "game-1")).data.players.size(), 3)

	var started: ContractResult = await alice.start_game("tbl-1", "game-1")
	assert_true(started.ok)
	assert_eq(started.data.status, "active")

	var alice_choice: ContractResult = await alice.submit_choice("tbl-1", "game-1", "paper")
	assert_true(alice_choice.ok)
	assert_eq(
		fake.requests[-1].body,
		{"game_type": "rock_paper_scissors", "action": "choose", "choice": "paper"},
	)
	assert_eq(alice_choice.data.you.role, "player")
	assert_eq(alice_choice.data.players[0].choice, "paper")
	assert_null(alice_choice.data.players[1].choice)
	assert_false(alice_choice.data.has("result"))

	var early_reveal: ContractResult = await alice.reveal_game("tbl-1", "game-1")
	assert_false(early_reveal.ok)
	assert_eq(early_reveal.status, 409)
	assert_eq(early_reveal.reason, "not_all_submitted")

	assert_true((await bob.submit_choice("tbl-1", "game-1", "rock")).ok)
	var carol_choice: ContractResult = await carol.submit_choice("tbl-1", "game-1", "scissors")
	assert_true(carol_choice.ok)
	assert_eq(carol_choice.data.status, "active")

	var all_submitted: ContractResult = await alice.get_game("tbl-1", "game-1")
	assert_eq(all_submitted.data.status, "active")
	assert_eq(all_submitted.data.players[0].submitted, true)
	assert_eq(all_submitted.data.players[0].choice, "paper")
	assert_null(all_submitted.data.players[1].choice)
	assert_null(all_submitted.data.players[2].choice)

	var completed: ContractResult = await alice.reveal_game("tbl-1", "game-1")
	assert_true(completed.ok)
	assert_eq(completed.data.status, "completed")
	assert_false(completed.data.has("result"))
	assert_eq(completed.data.players[0].choice, "paper")
	assert_eq(completed.data.players[1].choice, "rock")
	assert_eq(completed.data.players[2].choice, "scissors")
	assert_eq((await alice.list_games("tbl-1")).data.games[0].status, "completed")


func test_table_name_validation_and_rename() -> void:
	var fake = FakeContract.new()
	var organizer := _client(fake, "pt-alice")
	var member := _client(fake, "pt-bob")
	var created: ContractResult = await organizer.create_table()
	assert_true(created.ok)
	assert_eq(created.data.name, "Table")
	assert_eq(created.data.public_id, "A7F2")
	for invalid: Variant in ["", " ", " Table", "Table ", "a".repeat(65), "bad\tname", 42]:
		assert_false(ContractValidate.is_valid_table_name(invalid))
	for valid: Variant in ["A", "Table", "Friday Games", "a".repeat(64)]:
		assert_true(ContractValidate.is_valid_table_name(valid))

	var renamed: ContractResult = await organizer.rename_table("tbl-1", "Friday Games")
	assert_true(renamed.ok)
	assert_eq(renamed.data.name, "Friday Games")
	assert_eq(renamed.data.public_id, "A7F2")
	assert_eq(fake.requests[-1].method, "POST")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables/tbl-1/rename")
	assert_eq(fake.requests[-1].body, {"name": "Friday Games"})
	var same_name: ContractResult = await organizer.rename_table("tbl-1", "Friday Games")
	assert_true(same_name.ok)
	assert_eq(same_name.data.name, "Friday Games")

	var invalid_name: ContractResult = await organizer.rename_table("tbl-1", " Friday Games")
	assert_false(invalid_name.ok)
	assert_eq(invalid_name.status, 400)
	assert_eq(invalid_name.code, "invalid_request")

	var invitation: ContractResult = await organizer.create_invitation("tbl-1")
	assert_true(invitation.ok)
	assert_true((await member.accept_invitation(str(invitation.data.token))).ok)
	var member_view: ContractResult = await member.get_table("tbl-1")
	assert_eq(member_view.data.name, "Friday Games")
	assert_eq(member_view.data.public_id, "A7F2")
	var non_organizer: ContractResult = await member.rename_table("tbl-1", "Other")
	assert_false(non_organizer.ok)
	assert_eq(non_organizer.status, 403)
	assert_eq(non_organizer.code, "not_organizer")

	var anonymous := ContractClient.new(fake, "https://server.test")
	var unauthenticated: ContractResult = await anonymous.rename_table("tbl-1", "Other")
	assert_eq(unauthenticated.status, 401)
	var missing: ContractResult = await organizer.rename_table("tbl-missing", "Other")
	assert_eq(missing.status, 404)
	var outsider := _client(fake, "pt-dave")
	var not_member: ContractResult = await outsider.rename_table("tbl-1", "Other")
	assert_eq(not_member.status, 403)
	assert_eq(not_member.code, "not_a_member")

	fake.api("POST", "/v1/tables/tbl-1/close", fake.token_for("pt-alice"))
	var closed: ContractResult = await organizer.rename_table("tbl-1", "Other")
	assert_false(closed.ok)
	assert_eq(closed.status, 409)
	assert_eq(closed.reason, "table_closed")


func test_client_encodes_path_identifiers() -> void:
	var transport = ScriptedTransport.new()
	transport.handler = func(
		_method: String, url: String, _body: Variant, _token: String
	) -> ContractResult:
		if url.contains("/games/"):
			return (
				ContractResult
				. success(
					200,
					{
						"game_id": "g/1",
						"table_id": "a/b",
						"game_type": "rock_paper_scissors",
						"status": "open",
						"you": {"participant_id": "pt-alice", "role": "observer"},
						"players": [],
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
					"organizer_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "organizer"}],
					"current_game_id": null,
				}
			)
		)
	var client := ContractClient.new(transport, "https://server.test")
	await client.get_table("a/b")
	await client.get_game("a/b", "g/1")
	assert_eq(transport.requests[0].url, "https://server.test/v1/tables/a%2Fb")
	assert_eq(transport.requests[1].url, "https://server.test/v1/tables/a%2Fb/games/g%2F1")


func test_client_maps_contract_errors() -> void:
	var fake = FakeContract.new()
	var alice := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	await alice.create_table()
	var invitation: ContractResult = await alice.create_invitation("tbl-1")
	assert_true(invitation.ok)
	await alice.create_game("tbl-1", "rock_paper_scissors")

	await bob.accept_invitation("invite-token-1")
	var non_organizer: ContractResult = await bob.create_game("tbl-1", "rock_paper_scissors")
	assert_eq(non_organizer.status, 403)
	assert_eq(non_organizer.code, "not_organizer")

	var missing: ContractResult = await alice.get_table("tbl-missing")
	assert_eq(missing.status, 404)
	assert_eq(missing.code, "not_found")

	var invalid: ContractResult = await alice.create_game("tbl-1", "chess")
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
		return ContractResult.success(200, {"wire_version": 1, "contract_version": "1.0.0"})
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


func test_validators_ignore_unknown_fields_and_enforce_required_ones() -> void:
	var table := (
		ContractValidate
		. expect_table_view(
			{
				"table_id": "tbl-1",
				"name": "Friday Games",
				"public_id": "A7F2",
				"status": "open",
				"organizer_id": "pt-alice",
				"members": [{"participant_id": "pt-alice", "role": "organizer", "extra": true}],
				"current_game_id": null,
				"future_field": {"nested": true},
			}
		)
	)
	assert_true(table.ok)
	assert_eq(table.value.name, "Friday Games")
	assert_eq(table.value.public_id, "A7F2")
	assert_false(ContractValidate.expect_table_view({"table_id": "tbl-1", "status": "open"}).ok)
	assert_false(
		(
			ContractValidate
			. expect_table_view(
				{
					"table_id": "tbl-1",
					"name": "Table",
					"status": "archived",
					"organizer_id": "pt-alice",
					"public_id": "A7F2",
					"members": [{"participant_id": "pt-alice", "role": "organizer"}],
					"current_game_id": null,
				}
			)
			. ok
		)
	)
	for invalid_name: Variant in ["", " Table", "Table ", "bad\tname", "a".repeat(65)]:
		assert_false(
			(
				ContractValidate
				. expect_table_view(
					{
						"table_id": "tbl-1",
						"name": invalid_name,
						"public_id": "A7F2",
						"status": "open",
						"organizer_id": "pt-alice",
						"members": [{"participant_id": "pt-alice", "role": "organizer"}],
						"current_game_id": null,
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
					"public_id": "A7F2",
					"status": "open",
					"organizer_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "organizer"}],
					"current_game_id": null,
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
					"status": "open",
					"organizer_id": "pt-alice",
					"members": [{"participant_id": "pt-alice", "role": "organizer"}],
					"current_game_id": null,
				}
			)
			. ok
		)
	)

	var profiles := (
		ContractValidate
		. expect_table_view(
			{
				"table_id": "tbl-1",
				"name": "Friday Games",
				"public_id": "A7F2",
				"status": "open",
				"organizer_id": "pt-alice",
				"members":
				[
					{
						"participant_id": "pt-alice",
						"role": "organizer",
						"display_name": "Alice Wonder",
						"username": "alice_w",
					},
					{"participant_id": "pt-bob", "role": "member", "display_name": "Bob"},
					{"participant_id": "pt-carol", "role": "member", "username": null},
					{"participant_id": "pt-dave", "role": "member"},
				],
				"current_game_id": null,
			}
		)
	)
	assert_true(profiles.ok)
	assert_eq(profiles.value.members[0].get("display_name"), "Alice Wonder")
	assert_eq(profiles.value.members[0].get("username"), "alice_w")
	assert_eq(profiles.value.members[1].get("display_name"), "Bob")
	assert_false(profiles.value.members[1].has("username"))
	assert_eq(profiles.value.members[2].get("username"), null)
	assert_false(profiles.value.members[2].has("display_name"))
	assert_eq(profiles.value.members[3], {"participant_id": "pt-dave", "role": "member"})
	assert_false(
		(
			ContractValidate
			. expect_table_view(
				{
					"table_id": "tbl-1",
					"name": "Friday Games",
					"public_id": "A7F2",
					"status": "open",
					"organizer_id": "pt-alice",
					"members":
					[{"participant_id": "pt-alice", "role": "organizer", "display_name": 42}],
					"current_game_id": null,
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
					"name": "Friday Games",
					"public_id": "A7F2",
					"status": "open",
					"organizer_id": "pt-alice",
					"members":
					[{"participant_id": "pt-alice", "role": "organizer", "username": 42}],
					"current_game_id": null,
				}
			)
			. ok
		)
	)

	var game := (
		ContractValidate
		. expect_game_view(
			{
				"game_id": "game-1",
				"table_id": "tbl-1",
				"game_type": "rock_paper_scissors",
				"status": "completed",
				"you": {"participant_id": "pt-alice", "role": "player"},
				"players":
				[
					{"participant_id": "pt-alice", "submitted": true, "choice": "rock"},
					{"participant_id": "pt-bob", "submitted": true, "choice": null, "extra": 1},
				],
				"result": {"future": true},
				"future_field": true,
			}
		)
	)
	assert_true(game.ok)
	assert_false(game.value.has("result"))
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-1",
					"table_id": "tbl-1",
					"game_type": "rock_paper_scissors",
					"status": "revealed",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-1",
					"table_id": "tbl-1",
					"game_type": "rock_paper_scissors",
					"status": "resolved",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-1",
					"table_id": "tbl-1",
					"game_type": "rock_paper_scissors",
					"status": "active",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [{"participant_id": "pt-alice", "submitted": "yes", "choice": null}],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-1",
					"table_id": "tbl-1",
					"game_type": "rock_paper_scissors",
					"status": "active",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [{"participant_id": "pt-alice", "submitted": true}],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-1",
					"table_id": "tbl-1",
					"game_type": "rock_paper_scissors",
					"status": "active",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players":
					[{"participant_id": "pt-alice", "submitted": true, "choice": "lizard"}],
				}
			)
			. ok
		)
	)

	var generic := (
		ContractValidate
		. expect_game_view(
			{
				"game_id": "game-2",
				"table_id": "tbl-1",
				"game_type": "future_game",
				"status": "active",
				"you": {"participant_id": "pt-alice", "role": "player"},
				"players":
				[{"participant_id": "pt-alice", "future_state": 1}, {"participant_id": "pt-bob"}],
				"future_field": true,
			}
		)
	)
	assert_true(generic.ok)
	assert_eq(generic.value.players[0], {"participant_id": "pt-alice"})
	assert_false(generic.value.players[0].has("submitted"))
	assert_false(generic.value.players[0].has("choice"))
	assert_false(
		(
			ContractValidate
			. expect_game_view(
				{
					"game_id": "game-2",
					"table_id": "tbl-1",
					"game_type": "Bad-Type",
					"status": "active",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [],
				}
			)
			. ok
		)
	)
	assert_false(
		(
			ContractValidate
			. expect_rps_game_view(
				{
					"game_id": "game-2",
					"table_id": "tbl-1",
					"game_type": "future_game",
					"status": "active",
					"you": {"participant_id": "pt-alice", "role": "player"},
					"players": [],
				}
			)
			. ok
		)
	)

	var protocol := ContractValidate.expect_protocol_info(
		{"wire_version": 1.0, "contract_version": "1.0.0", "game_types": ["rock_paper_scissors"]}
	)
	assert_true(protocol.ok)
	assert_eq(protocol.value.wire_version, 1)
	assert_false(
		(
			ContractValidate
			. expect_protocol_info(
				{"wire_version": 1, "contract_version": "1.0.0", "game_types": []}
			)
			. ok
		)
	)

	var games := (
		ContractValidate
		. expect_game_list(
			{
				"games":
				[
					{
						"game_id": "game-1",
						"game_type": "rock_paper_scissors",
						"status": "completed",
						"player_ids": ["pt-alice", "pt-bob"],
						"extra": true,
					}
				]
			}
		)
	)
	assert_true(games.ok)
	assert_eq(games.value.games[0].player_ids.size(), 2)
	assert_false(ContractValidate.expect_game_list({"games": "bad"}).ok)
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
					"message": "The player already submitted a different choice.",
					"details": {"reason": "choice_locked"},
				},
			},
		)
	)
	assert_eq(conflict.status, 409)
	assert_eq(conflict.code, "conflict")
	assert_eq(conflict.reason, "choice_locked")
	assert_eq(conflict.message, "The player already submitted a different choice.")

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


func test_organizer_table_authority_is_independent_of_game_role() -> void:
	var fake = FakeContract.new()
	var organizer := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	await organizer.create_table()
	await organizer.create_invitation("tbl-1")
	await bob.accept_invitation("invite-token-1")
	await carol.accept_invitation("invite-token-1")
	var opened: ContractResult = await organizer.create_game("tbl-1", "rock_paper_scissors")
	assert_eq(opened.data.you.role, "observer")
	await bob.join_game("tbl-1", "game-1")
	await carol.join_game("tbl-1", "game-1")
	var started: ContractResult = await organizer.start_game("tbl-1", "game-1")
	assert_eq(started.data.you.role, "observer")
	assert_eq(started.data.status, "active")

	var observer_action: ContractResult = await organizer.submit_choice("tbl-1", "game-1", "rock")
	assert_false(observer_action.ok)
	assert_eq(observer_action.status, 403)
	assert_eq(observer_action.code, "not_a_player")

	assert_true((await bob.submit_choice("tbl-1", "game-1", "paper")).ok)
	assert_true((await carol.submit_choice("tbl-1", "game-1", "scissors")).ok)
	var observer_view: ContractResult = await organizer.get_game("tbl-1", "game-1")
	assert_eq(observer_view.data.status, "active")
	assert_null(observer_view.data.players[0].choice)
	assert_null(observer_view.data.players[1].choice)

	var unauthorized_reveal: ContractResult = await bob.reveal_game("tbl-1", "game-1")
	assert_false(unauthorized_reveal.ok)
	assert_eq(unauthorized_reveal.status, 403)
	assert_eq(unauthorized_reveal.code, "not_organizer")

	var revealed: ContractResult = await organizer.reveal_game("tbl-1", "game-1")
	assert_true(revealed.ok)
	assert_eq(revealed.data.status, "completed")
	assert_eq(revealed.data.players[0].choice, "paper")
	assert_eq(revealed.data.players[1].choice, "scissors")


func test_client_leave_and_close_table_flow() -> void:
	var fake = FakeContract.new()
	var organizer := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var carol := _client(fake, "pt-carol")
	await organizer.create_table()
	await organizer.create_invitation("tbl-1")
	await bob.accept_invitation("invite-token-1")
	await carol.accept_invitation("invite-token-1")

	var removed: ContractResult = await bob.remove_member("tbl-1", "pt-bob")
	assert_true(removed.ok)
	assert_eq(removed.status, 204)
	assert_eq(fake.requests[-1].method, "DELETE")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables/tbl-1/members/pt-bob")
	assert_eq(fake.requests[-1].token, "token-pt-bob")
	assert_null(fake.requests[-1].body)
	var former_member: ContractResult = await bob.get_table("tbl-1")
	assert_false(former_member.ok)
	assert_eq(former_member.status, 403)
	assert_eq(former_member.code, "not_a_member")

	var organizer_leave: ContractResult = await organizer.remove_member("tbl-1", "pt-alice")
	assert_false(organizer_leave.ok)
	assert_eq(organizer_leave.status, 409)
	assert_eq(organizer_leave.reason, "organizer_must_close")
	assert_eq(
		ContractProtocol.conflict_message(organizer_leave.reason, organizer_leave.message),
		"The organiser must close the table instead of leaving.",
	)

	var remove_other: ContractResult = await carol.remove_member("tbl-1", "pt-alice")
	assert_false(remove_other.ok)
	assert_eq(remove_other.status, 403)
	assert_eq(remove_other.code, "not_organizer")

	var non_organizer_close: ContractResult = await carol.close_table("tbl-1")
	assert_false(non_organizer_close.ok)
	assert_eq(non_organizer_close.status, 403)
	assert_eq(non_organizer_close.code, "not_organizer")

	var closed: ContractResult = await organizer.close_table("tbl-1")
	assert_true(closed.ok)
	assert_eq(closed.data.get("status"), "closed")
	assert_eq(closed.data.get("organizer_id"), "pt-alice")
	assert_eq(closed.data.get("members").size(), 2)
	assert_eq(fake.requests[-1].method, "POST")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables/tbl-1/close")
	assert_eq(fake.requests[-1].token, "token-pt-alice")
	assert_null(fake.requests[-1].body)

	var repeated_close: ContractResult = await organizer.close_table("tbl-1")
	assert_true(repeated_close.ok)
	assert_eq(repeated_close.data.get("status"), "closed")

	var closed_leave: ContractResult = await carol.remove_member("tbl-1", "pt-carol")
	assert_false(closed_leave.ok)
	assert_eq(closed_leave.status, 409)
	assert_eq(closed_leave.reason, "table_closed")
	var closed_invite: ContractResult = await bob.accept_invitation("invite-token-1")
	assert_false(closed_invite.ok)
	assert_eq(closed_invite.status, 409)
	assert_eq(closed_invite.reason, "table_closed")


func test_client_leave_rejected_for_active_game_member() -> void:
	var fake = FakeContract.new()
	var organizer := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	await organizer.create_table()
	await organizer.create_invitation("tbl-1")
	await bob.accept_invitation("invite-token-1")
	await organizer.create_game("tbl-1", "rock_paper_scissors")
	await bob.join_game("tbl-1", "game-1")
	await organizer.join_game("tbl-1", "game-1")
	await organizer.start_game("tbl-1", "game-1")

	var leave: ContractResult = await bob.remove_member("tbl-1", "pt-bob")
	assert_false(leave.ok)
	assert_eq(leave.status, 409)
	assert_eq(leave.reason, "active_game_member")
	assert_eq(
		ContractProtocol.conflict_message(leave.reason, leave.message),
		"A player in an active game cannot leave the table.",
	)

	var closed: ContractResult = await organizer.close_table("tbl-1")
	assert_true(closed.ok)
	var games: ContractResult = await organizer.list_games("tbl-1")
	assert_eq(games.data.games[0].status, "cancelled")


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
	assert_eq(transport.requests[0].url, "https://server.test/v1/tables/a%2Fb/members/p%2Ft")
	assert_eq(transport.requests[0].token, "token-1")
	assert_null(transport.requests[0].body)


func test_client_lists_my_open_tables_in_creation_order() -> void:
	var fake = FakeContract.new()
	var organizer := _client(fake, "pt-alice")
	var bob := _client(fake, "pt-bob")
	var dave := _client(fake, "pt-dave")

	var empty_result: ContractResult = await organizer.list_tables()
	assert_true(empty_result.ok)
	assert_eq(empty_result.data.get("tables"), [])
	assert_eq(fake.requests[-1].method, "GET")
	assert_eq(fake.requests[-1].url, "https://server.test/v1/tables")
	assert_eq(fake.requests[-1].token, "token-pt-alice")
	assert_null(fake.requests[-1].body)

	var first: ContractResult = await organizer.create_table()
	var second: ContractResult = await organizer.create_table()
	var first_id := str(first.data.get("table_id", ""))
	var second_id := str(second.data.get("table_id", ""))
	var first_invite: ContractResult = await organizer.create_invitation(first_id)
	assert_true((await bob.accept_invitation(str(first_invite.data.token))).ok)

	var organizer_list: ContractResult = await organizer.list_tables()
	assert_true(organizer_list.ok)
	assert_eq(organizer_list.data.tables.size(), 2)
	assert_eq(organizer_list.data.tables[0].get("table_id"), first_id)
	assert_eq(organizer_list.data.tables[0].get("name"), "Table")
	assert_eq(organizer_list.data.tables[0].get("public_id"), "A7F2")
	assert_eq(organizer_list.data.tables[0].get("status"), "open")
	assert_eq(organizer_list.data.tables[1].get("table_id"), second_id)
	assert_eq(organizer_list.data.tables[1].get("public_id"), "B8C3")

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

	var closed: ContractResult = await organizer.close_table(first_id)
	assert_true(closed.ok)
	var after_close: ContractResult = await organizer.list_tables()
	assert_eq(after_close.data.tables.size(), 1)
	assert_eq(after_close.data.tables[0].get("table_id"), second_id)
	assert_eq((await bob.list_tables()).data.get("tables"), [])

	var second_invite: ContractResult = await organizer.create_invitation(second_id)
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
		"organizer_id": "pt-alice",
		"members": [{"participant_id": "pt-alice", "role": "organizer"}],
		"current_game_id": null,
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
	assert_eq(transport.requests[0].url, "https://server.test/v1/tables")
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
