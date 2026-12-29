extends AuthChannel

## Scripted identity channel for app tests. It keeps Telegram out of the
## domain protocol boundary just like production integrations do.

var init_data_value := ""
var embedded := false
var launch_invite_token_value := ""
var launch_invite_public_id_value := ""
var result: ContractResult = ContractResult.failure(0, "invalid_request", "unset")
var activate_calls := 0
var authenticate_calls: Array[String] = []


func activate() -> void:
	activate_calls += 1


func init_data() -> String:
	return init_data_value


func is_embedded() -> bool:
	return embedded


func launch_invite_token() -> String:
	return launch_invite_token_value


func launch_invite_public_id() -> String:
	return launch_invite_public_id_value


func authenticate(init_data: String) -> ContractResult:
	authenticate_calls.append(init_data)
	return result


static func session_for(
	user_id: String = "pt-alice", display_name: String = "Alice"
) -> ContractResult:
	return (
		ContractResult
		. success(
			200,
			{
				"access_token": "token-%s" % user_id,
				"token_type": "Bearer",
				"expires_at": "2099-01-01T00:00:00Z",
				"user": {"id": user_id, "display_name": display_name, "username": ""},
			},
		)
	)
