extends RefCounted

## Scripted transport for focused ContractClient and validation tests.

var handler: Callable
var requests: Array = []


func request_json(
	method: String, url: String, body: Variant = null, token: String = ""
) -> ContractResult:
	(
		requests
		. append(
			{
				"method": method,
				"url": url,
				"body": body.duplicate(true) if typeof(body) == TYPE_DICTIONARY else body,
				"token": token,
			}
		)
	)
	if not handler.is_valid():
		return ContractResult.failure(0, "network_error", "No scripted response.")
	var response: Variant = handler.call(method, url, body, token)
	if response is ContractResult:
		return response
	return ContractResult.failure(
		0, "invalid_response", "Scripted transport returned an invalid response."
	)
