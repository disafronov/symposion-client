extends "res://tests/test_case.gd"

const FakeBridge = preload("res://tests/helpers/fake_bridge.gd")


func test_router_parses_routes() -> void:
	assert_eq(ClientRouter.parse_route("/"), {"name": "home"})
	assert_eq(ClientRouter.parse_route("/join/code-1"), {"name": "join", "code": "code-1"})
	assert_eq(ClientRouter.parse_route("/join/a%2Fb"), {"name": "join", "code": "a/b"})
	assert_eq(ClientRouter.parse_route("/tables/tbl-1"), {"name": "table", "id": "tbl-1"})
	assert_eq(ClientRouter.parse_route("/tables/tbl-1/extra"), {"name": "not_found"})
	assert_eq(ClientRouter.parse_route("/unknown"), {"name": "not_found"})
	assert_eq(
		ClientRouter.parse_route("/join/%E0%A4%A"),
		{"name": "join", "code": "%E0%A4%A"},
	)


func test_router_extracts_invite_codes() -> void:
	assert_eq(ClientRouter.extract_invite_code("  invite-1  "), "invite-1")
	assert_eq(ClientRouter.extract_invite_code("https://client.test/join/invite-1"), "invite-1")
	assert_eq(
		ClientRouter.extract_invite_code("https://client.test/join/a%2Fb?source=qr"),
		"a/b",
	)
	assert_eq(ClientRouter.extract_invite_code("/join/invite-1/"), "invite-1")
	assert_eq(ClientRouter.extract_invite_code("   "), "")
	assert_eq(ClientRouter.extract_invite_code("https://client.test/tables/tbl-1"), "")
	assert_eq(ClientRouter.extract_invite_code("has space"), "")
	assert_eq(ClientRouter.extract_invite_code("bad/code"), "")
	assert_eq(ClientRouter.invite_path("a/b?"), "/join/a%2Fb%3F")
	assert_eq(ClientRouter.table_path("a/b"), "/tables/a%2Fb")


func test_router_encodes_and_parses_telegram_start_param() -> void:
	assert_eq(ClientRouter.invite_start_param("invite-token-1"), "join_aW52aXRlLXRva2VuLTE")
	assert_eq(ClientRouter.invite_start_param("a/b?c"), "join_YS9iP2M")
	assert_eq(ClientRouter.invite_start_param(""), "")
	for token: String in ["invite-token-1", "a/b?c", "  padded token  ", "кириллица"]:
		var payload := ClientRouter.invite_start_param(token)
		assert_eq(ClientRouter.parse_start_param(payload), token)
	for payload: String in [
		"",
		"invite-token-1",
		" join_aW52aXRlLXRva2VuLTE",
		"join_",
		"join_invalid!",
		"join_A",
		"join_aW52aXRlLXRva2VuLTE=",
		"join__w",
	]:
		assert_eq(
			ClientRouter.parse_start_param(payload),
			"",
			"invalid start param %s should be rejected" % payload,
		)


func test_session_store_round_trip_and_expiry() -> void:
	var bridge: BrowserBridge = FakeBridge.new()
	var session := {
		"access_token": "token-pt-alice",
		"token_type": "Bearer",
		"expires_at": "2099-01-01T00:00:00Z",
		"user": {"id": "pt-alice", "display_name": "Alice"},
	}
	SessionStore.save_session(bridge, session)
	assert_eq(SessionStore.load_session(bridge).get("user").get("id"), "pt-alice")

	bridge.storage[SessionStore.STORAGE_KEY] = (
		JSON
		. stringify(
			{
				"access_token": "token-pt-alice",
				"token_type": "Bearer",
				"expires_at": "2000-01-01T00:00:00Z",
				"user": {"id": "pt-alice", "display_name": "Alice"},
			}
		)
	)
	assert_true(SessionStore.load_session(bridge).is_empty())
	assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_session_store_discards_corrupt_sessions() -> void:
	for raw: String in ["not-json", JSON.stringify({"access_token": 1}), JSON.stringify([])]:
		var bridge: BrowserBridge = FakeBridge.new()
		bridge.storage[SessionStore.STORAGE_KEY] = raw
		assert_true(SessionStore.load_session(bridge).is_empty())
		assert_eq(bridge.storage_get(SessionStore.STORAGE_KEY), "")


func test_auth_session_validation() -> void:
	var checked := (
		ContractValidate
		. expect_auth_session(
			{
				"access_token": "token",
				"token_type": "bearer",
				"expires_at": null,
				"user": {"id": "pt-alice", "display_name": "Alice", "username": "alice"},
				"participant_id": "pt-alice",
			}
		)
	)
	assert_true(checked.ok)
	assert_eq(checked.value.user.username, "alice")
	var invalid := ContractValidate.expect_auth_session(
		{"access_token": "token", "token_type": "Custom", "user": {"id": "a", "display_name": "A"}}
	)
	assert_false(invalid.ok)
