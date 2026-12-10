extends Logger
## Forwards Godot's log to the client: errors become reports, the rest breadcrumbs.
##
## Godot calls a logger from whatever thread logged, so this only hands the data over;
## the client queues it under a lock and sends it from the main thread. Nothing here may
## print or push errors, or it would be called again for its own output.

var _client: WeakRef


func _init(client: Object) -> void:
	_client = weakref(client)


func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var client: Object = _client.get_ref()
	if client != null:
		client._on_log_error(function, file, line, code, rationale, error_type, script_backtraces)


func _log_message(message: String, error: bool) -> void:
	var client: Object = _client.get_ref()
	if client != null:
		client._on_log_message(message, error)
