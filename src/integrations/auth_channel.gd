class_name AuthChannel
extends RefCounted

## Identity integration boundary. The domain client only consumes the opaque
## bearer token returned by a channel; Telegram is one implementation
## (TelegramIntegration), not part of the domain protocol.


func activate() -> void:
	pass


func init_data() -> String:
	return ""


func launch_invite_token() -> String:
	return ""


func launch_invite_public_id() -> String:
	return ""


func authenticate(_init_data: String) -> ContractResult:
	return ContractResult.failure(0, "invalid_request", "No authentication channel is configured.")
