extends RefCounted
## Sends requests with [HTTPRequest] nodes, so it works on every platform Godot exports to,
## the web included (where the browser's fetch is used).
##
## A transport has one method, [method send], which takes a request dictionary
## ([code]method[/code], [code]url[/code], [code]headers[/code], [code]body[/code],
## [code]timeout[/code], and [code]raw_body[/code], a [PackedByteArray] sent instead of
## [code]body[/code] for attachment uploads) and returns, possibly after awaiting,
## [code]{"status": int, "body": String, "error": String}[/code], with status 0 when no
## response was received. Pass your own as the [code]transport[/code] option to test or proxy.

var _host: WeakRef


func _init(host: Node) -> void:
	_host = weakref(host)


func send(request: Dictionary) -> Dictionary:
	var host: Node = _host.get_ref()
	if host == null or not host.is_inside_tree():
		return {"status": 0, "body": "", "error": "the client isn't in the scene tree"}
	var http := HTTPRequest.new()
	http.timeout = float(request.get("timeout", 10.0))
	host.add_child(http)
	var method := HTTPClient.METHOD_POST if request.get("method", "GET") == "POST" else HTTPClient.METHOD_GET
	var headers: PackedStringArray = request.get("headers", PackedStringArray())
	var err: Error
	if request.get("raw_body") is PackedByteArray:
		err = http.request_raw(request["url"], headers, method, request["raw_body"])
	else:
		err = http.request(request["url"], headers, method, request.get("body", ""))
	if err != OK:
		http.queue_free()
		return {"status": 0, "body": "", "error": "could not start the request (%s)" % error_string(err)}
	var completed: Array = await http.request_completed
	http.queue_free()
	var result: int = completed[0]
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"status": 0, "body": "", "error": _describe(result)}
	var body: PackedByteArray = completed[3]
	return {"status": int(completed[1]), "body": body.get_string_from_utf8(), "error": ""}


static func _describe(result: int) -> String:
	match result:
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR:
			return "could not connect"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "could not resolve the host name"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLS handshake failed"
		HTTPRequest.RESULT_TIMEOUT:
			return "timed out"
		HTTPRequest.RESULT_NO_RESPONSE:
			return "no response"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "response too large"
		_:
			return "request failed (HTTPRequest result %d)" % result
