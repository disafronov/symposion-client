class_name ContractResult
extends RefCounted

## Outcome of one contract request without exceptions.
## Failure results keep the HTTP status, stable error code, diagnostic message
## and, for conflicts, the stable conflict reason.

var ok := false
var status := 0
var data: Dictionary = {}
var code := ""
var message := ""
var reason := ""


static func success(p_status: int, p_data: Dictionary) -> ContractResult:
	var result := ContractResult.new()
	result.ok = true
	result.status = p_status
	result.data = p_data
	return result


static func failure(
	p_status: int, p_code: String, p_message: String, p_reason: String = ""
) -> ContractResult:
	var result := ContractResult.new()
	result.status = p_status
	result.code = p_code
	result.message = p_message
	result.reason = p_reason
	return result
