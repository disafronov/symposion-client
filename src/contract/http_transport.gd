class_name HttpRequestTransport
extends Node

## HTTP/JSON transport built on Godot HTTPRequest. Requests are serialized so
## a session reset or re-authentication can start safely while an old polling
## request is still finishing.

signal became_idle

var _request: HTTPRequest
var _busy := false


func _init() -> void:
	_request = HTTPRequest.new()
	_request.timeout = 15.0
	add_child(_request)


func request_json(
	method: String, url: String, body: Variant = null, token: String = ""
) -> ContractResult:
	while _busy:
		await became_idle
	_busy = true
	var headers := PackedStringArray(["Accept: application/json"])
	if body != null:
		headers.append("Content-Type: application/json")
	if token != "":
		headers.append("Authorization: Bearer %s" % token)
	var method_code := _method_code(method)
	var body_text := ""
	if body != null:
		body_text = JSON.stringify(body)
	var request_error := _request.request(url, headers, method_code, body_text)
	if request_error != OK:
		_finish_request()
		return ContractResult.failure(0, "network_error", "Unable to reach the Symposion server.")
	var completed: Array = await _request.request_completed
	_finish_request()
	if completed.size() < 4 or int(completed[0]) != HTTPRequest.RESULT_SUCCESS:
		return ContractResult.failure(0, "network_error", "Unable to reach the Symposion server.")
	var response_code := int(completed[1])
	var response_body: PackedByteArray = completed[3]
	return _result_from_response(response_code, response_body.get_string_from_utf8())


func _finish_request() -> void:
	_busy = false
	became_idle.emit()


## Maps a contract HTTP method name to the Godot HTTPClient method code.
static func _method_code(method: String) -> int:
	match method:
		"POST":
			return HTTPClient.METHOD_POST
		"DELETE":
			return HTTPClient.METHOD_DELETE
		_:
			return HTTPClient.METHOD_GET


## Parses a response payload into a contract result, supporting empty 204 replies.
static func _result_from_response(response_code: int, text: String) -> ContractResult:
	var parsed: Variant = null
	if text.strip_edges() != "":
		var json := JSON.new()
		if json.parse(text) == OK:
			parsed = json.data
	if response_code < 200 or response_code >= 300:
		return _failure_from_envelope(response_code, parsed)
	if response_code == 204:
		return ContractResult.success(response_code, {})
	if typeof(parsed) != TYPE_DICTIONARY:
		return ContractResult.failure(
			response_code, "invalid_response", "The server returned an invalid response."
		)
	return ContractResult.success(response_code, parsed)


static func _failure_from_envelope(response_code: int, parsed: Variant) -> ContractResult:
	var code := "unauthenticated" if response_code == 401 else "http_error"
	var message := "Server returned HTTP %d." % response_code
	var reason := ""
	if typeof(parsed) == TYPE_DICTIONARY:
		var error_value: Variant = parsed.get("error")
		if typeof(error_value) == TYPE_DICTIONARY:
			var error_record: Dictionary = error_value
			if typeof(error_record.get("code")) == TYPE_STRING and error_record.get("code") != "":
				code = String(error_record.get("code"))
			if (
				typeof(error_record.get("message")) == TYPE_STRING
				and error_record.get("message") != ""
			):
				message = String(error_record.get("message"))
			var details: Variant = error_record.get("details")
			if typeof(details) == TYPE_DICTIONARY:
				var details_record: Dictionary = details
				if (
					typeof(details_record.get("reason")) == TYPE_STRING
					and details_record.get("reason") != ""
				):
					reason = String(details_record.get("reason"))
	return ContractResult.failure(response_code, code, message, reason)
