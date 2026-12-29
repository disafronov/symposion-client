extends RefCounted

## Delegating transport that can hold one matching request until released so
## tests can exercise session reset with in-flight requests.

signal released

var inner: Object
var gate_suffix := ""
var one_shot := false
var paused := false


func request_json(
	method: String, url: String, body: Variant = null, token: String = ""
) -> ContractResult:
	if gate_suffix != "" and url.ends_with(gate_suffix):
		if one_shot:
			gate_suffix = ""
		paused = true
		await released
	return inner.request_json(method, url, body, token)


func release() -> void:
	released.emit()
