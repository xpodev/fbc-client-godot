class_name XpoFeedbackClient
extends Node
## Client for the Xpo Feedback Center: feedback, support requests, error reports and analytics.
##
## The plugin registers one as the [code]XpoFeedback[/code] autoload and configures it from
## [b]Project Settings › Xpo Feedback[/b]. You can also call [method configure] yourself.
## [br][br]
## Calls that talk to the server are coroutines that return an [XpoFeedbackResult]:
## [codeblock]
## var result := await XpoFeedback.send_feedback("The boss in level 3 is too hard", {"rating": 3})
## if not result.ok:
##     status_label.text = "Couldn't send your feedback."
## [/codeblock]
## Telemetry ([method report_error], [method track]) never interrupts the game: failures
## are logged as warnings and otherwise ignored.
## [br][br]
## Feedback, support requests and errors can carry files (a screenshot, a save, a log) in the
## [code]attachments[/code] option, when the key has the [code]attachments[/code] capability.

## Emitted when [method configure] succeeds.
signal configured

const VERSION := "0.2.0"
const SDK := "xpo-feedback-godot/" + VERSION

## Prefix of the client's own log messages; they are never reported back.
const LOG_PREFIX := "[Xpo Feedback]"

## Project settings read by the autoload (registered by the editor plugin).
const SETTING_KEY := "xpo_feedback/general/key"
const SETTING_BASE_URL := "xpo_feedback/general/base_url"
const SETTING_RELEASE := "xpo_feedback/general/release"
const SETTING_ENVIRONMENT := "xpo_feedback/general/environment"
const SETTING_CAPTURE_SCRIPT_ERRORS := "xpo_feedback/errors/capture_script_errors"
const SETTING_CAPTURE_ENGINE_ERRORS := "xpo_feedback/errors/capture_engine_errors"
const SETTING_LOG_BREADCRUMBS := "xpo_feedback/errors/log_breadcrumbs"
const SETTING_CAPTURE_IN_EDITOR := "xpo_feedback/errors/capture_in_editor"
const SETTING_BATCH_SIZE := "xpo_feedback/analytics/batch_size"
const SETTING_FLUSH_INTERVAL := "xpo_feedback/analytics/flush_interval"

const DEFAULTS := {
	"key": "",
	"base_url": "",
	"release": "",
	"environment": "",
	"context": {},
	"timeout": 10.0,
	"upload_timeout": 120.0,
	"retries": 2,
	"max_breadcrumbs": 50,
	"batch_size": 20,
	"flush_interval": 10.0,
	"anonymous_id": "",
	"capture_script_errors": true,
	"capture_engine_errors": true,
	"log_breadcrumbs": true,
	"capture_in_editor": false,
	"max_automatic_reports_per_minute": 10,
	"transport": null,
}

const LEVELS := ["fatal", "error", "warning", "info"]
const MAX_QUEUED_EVENTS := 10000
const MAX_BATCH := 100
const ANONYMOUS_ID_FILE := "user://xpo_feedback.cfg"

## What a file can be attached to; for "errors" use the event id [method report_error] returned.
const ATTACHMENT_TARGETS := ["feedback", "support", "errors"]

const _CONTENT_TYPES := {
	"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp",
	"gif": "image/gif", "txt": "text/plain", "log": "text/plain", "csv": "text/csv",
	"json": "application/json", "xml": "application/xml", "zip": "application/zip",
	"gz": "application/gzip", "pdf": "application/pdf", "tres": "text/plain", "cfg": "text/plain",
	"wav": "audio/wav", "ogg": "audio/ogg", "mp4": "video/mp4",
}

## Frames from files under this folder (the addon itself) are left out of stack traces.
const ADDON_DIR := "/addons/xpo_feedback/"

const _FeedbackLogger := preload("feedback_logger.gd")
const _HttpTransport := preload("http_transport.gd")
const _ReportThrottle := preload("report_throttle.gd")

## Stable id of this install, sent with analytics events (stored in [code]user://[/code]).
var anonymous_id := ""

## Random id of this run of the game, sent with analytics events.
var session_id := ""

## The ingestion API's base URL, without a trailing slash.
var base_url := ""

## Multiplies retry delays. Tests set it near 0.
var _backoff_scale := 1.0

var _configured := false
var _closed := false
var _options := {}
var _key := ""
var _release := ""
var _environment := ""
var _transport: Object
var _context := {}
var _user := {}

var _queue: Array = []
var _flush_requested := false
var _flush_due_msec := -1
var _flush_not_before_msec := 0
var _flushing := false
signal _flush_finished

## Guards what the logger touches from other threads.
var _mutex := Mutex.new()
var _breadcrumbs: Array = []
var _pending_errors: Array = []

var _logger: Logger
var _throttle: RefCounted
var _capture_script_errors := false
var _capture_engine_errors := false
var _log_breadcrumbs := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if _configured or not _is_project_autoload():
		return
	var key := str(ProjectSettings.get_setting(SETTING_KEY, "")).strip_edges()
	var url := str(ProjectSettings.get_setting(SETTING_BASE_URL, "")).strip_edges()
	if key.is_empty() or url.is_empty():
		return  # Configured from code later, or not at all.
	configure({
		"key": key,
		"base_url": url,
		"release": ProjectSettings.get_setting(SETTING_RELEASE, ""),
		"environment": ProjectSettings.get_setting(SETTING_ENVIRONMENT, ""),
		"capture_script_errors": ProjectSettings.get_setting(SETTING_CAPTURE_SCRIPT_ERRORS, true),
		"capture_engine_errors": ProjectSettings.get_setting(SETTING_CAPTURE_ENGINE_ERRORS, true),
		"log_breadcrumbs": ProjectSettings.get_setting(SETTING_LOG_BREADCRUMBS, true),
		"capture_in_editor": ProjectSettings.get_setting(SETTING_CAPTURE_IN_EDITOR, false),
		"batch_size": ProjectSettings.get_setting(SETTING_BATCH_SIZE, 20),
		"flush_interval": ProjectSettings.get_setting(SETTING_FLUSH_INTERVAL, 10.0),
	})


func _process(_delta: float) -> void:
	if _configured:
		_pump(Time.get_ticks_msec())


func _exit_tree() -> void:
	_remove_logger()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			# Quitting or going to the background (mobile): send what we have.
			if _configured and queued_events() > 0:
				flush()
		NOTIFICATION_PREDELETE:
			_remove_logger()


# ------------------------------------------------------------------ setup

## Configure the client. Required: [code]key[/code] and [code]base_url[/code]. See the README
## for every option. Calling it again replaces the configuration.
func configure(options: Dictionary) -> void:
	var opts := DEFAULTS.duplicate()
	for k in options:
		if not DEFAULTS.has(k):
			push_warning("%s unknown option '%s'" % [LOG_PREFIX, k])
		opts[k] = options[k]
	var key := str(opts["key"]).strip_edges()
	var url := str(opts["base_url"]).strip_edges().trim_suffix("/")
	if key.is_empty():
		push_error("%s a software key is required (option 'key')" % LOG_PREFIX)
		return
	if url.is_empty():
		push_error("%s the Feedback Center URL is required (option 'base_url')" % LOG_PREFIX)
		return

	_remove_logger()
	_options = opts
	_key = key
	base_url = url
	_closed = false
	_transport = opts["transport"] if opts["transport"] != null else _HttpTransport.new(self)
	if session_id.is_empty():
		session_id = _new_id()

	_release = str(opts["release"]).strip_edges()
	if _release.is_empty():
		_release = str(ProjectSettings.get_setting("application/config/version", ""))
	_environment = str(opts["environment"]).strip_edges()
	if _environment.is_empty():
		if OS.has_feature("editor"):
			_environment = "editor"
		elif OS.is_debug_build():
			_environment = "development"
		else:
			_environment = "production"
	anonymous_id = str(opts["anonymous_id"]).strip_edges()
	if anonymous_id.is_empty():
		anonymous_id = _stored_anonymous_id()

	_context = _default_context()
	if not _release.is_empty():
		_context["app_version"] = _release
	var extra: Variant = opts["context"]
	if extra is Dictionary:
		_context.merge(extra, true)

	var automatic: bool = not OS.has_feature("editor") or bool(opts["capture_in_editor"])
	_capture_script_errors = bool(opts["capture_script_errors"]) and automatic
	_capture_engine_errors = bool(opts["capture_engine_errors"]) and automatic
	_log_breadcrumbs = bool(opts["log_breadcrumbs"])
	_throttle = _ReportThrottle.new(int(opts["max_automatic_reports_per_minute"]), 60.0)
	if _capture_script_errors or _capture_engine_errors or _log_breadcrumbs:
		_logger = _FeedbackLogger.new(self)
		OS.add_logger(_logger)

	_configured = true
	configured.emit()


## Whether [method configure] has been called successfully.
func is_configured() -> bool:
	return _configured


# ------------------------------------------------------------------ identity

## Attach a player to everything sent afterwards: [code]{"id": ..., "email": ..., "name": ...}[/code],
## all optional. Pass [code]{}[/code] to clear it.
func set_user(user: Dictionary) -> void:
	_user = _clean_user(user)


## Add or override one context value sent with every later report. [code]null[/code] removes it.
func set_context(key: String, value: Variant) -> void:
	if value == null:
		_context.erase(key)
	else:
		_context[key] = value


## What may this key do? On success [code]result.data[/code] holds [code]application[/code],
## [code]application_name[/code], [code]kind[/code] and [code]capabilities[/code], e.g.
## [code]"support" in result.data.capabilities[/code].
func get_key_info() -> XpoFeedbackResult:
	var result := await _request("GET", "/key", null)
	if result.ok and not (result.data is Dictionary):
		return XpoFeedbackResult.failure("unexpected response from the Feedback Center", result.status)
	return result


# ------------------------------------------------------------------ feedback & support

## Send feedback. Options: [code]rating[/code] (1–5), [code]category[/code], [code]user[/code],
## [code]context[/code], [code]metadata[/code], [code]attachments[/code] (see
## [method upload_attachment]). On success [code]result.id[/code] is the ticket id, and
## [code]result.attachments[/code] / [code]result.failed_attachments[/code] say what happened
## to each file: a file that fails doesn't make the result fail, since the feedback was sent.
func send_feedback(message: String, options := {}) -> XpoFeedbackResult:
	if message.strip_edges().is_empty():
		return _invalid("the feedback message is empty")
	var rating: Variant = options.get("rating")
	if rating != null and (int(rating) < 1 or int(rating) > 5):
		return _invalid("rating must be between 1 and 5")
	var files_error := _check_attachments(options.get("attachments", []))
	if not files_error.is_empty():
		return _invalid(files_error)
	var body := {
		"message": message,
		"category": _non_empty(options.get("category")),
		"rating": int(rating) if rating != null else null,
		"user": _user_for(options),
		"context": _merge_context(options.get("context")),
		"metadata": options.get("metadata", {}),
	}
	var result := await _request("POST", "/feedback", body)
	return await _upload_all("feedback", result, options.get("attachments", []))


## Open a support request. Options: [code]user[/code] (how to reach the player),
## [code]category[/code], [code]context[/code], [code]metadata[/code], [code]attachments[/code]
## (as in [method send_feedback]). On success [code]result.id[/code] is the ticket id.
func request_support(subject: String, message: String, options := {}) -> XpoFeedbackResult:
	if subject.strip_edges().is_empty():
		return _invalid("the subject is empty")
	if message.strip_edges().is_empty():
		return _invalid("the message is empty")
	var files_error := _check_attachments(options.get("attachments", []))
	if not files_error.is_empty():
		return _invalid(files_error)
	var body := {
		"subject": subject,
		"message": message,
		"category": _non_empty(options.get("category")),
		"user": _user_for(options),
		"context": _merge_context(options.get("context")),
		"metadata": options.get("metadata", {}),
	}
	var result := await _request("POST", "/support", body)
	return await _upload_all("support", result, options.get("attachments", []))


# ------------------------------------------------------------------ attachments

## Attach a file to feedback, a support request or an error report this key sent, using the
## id it returned. [param target] is "feedback", "support" or "errors". The key needs the
## [code]attachments[/code] capability. A file is a dictionary, one of:
## [codeblock]
## {"path": "user://save1.dat"}                          # read from disk
## {"filename": "replay.bin", "data": PackedByteArray}   # bytes
## {"filename": "notes.txt", "text": "..."}              # text, sent as UTF-8
## {"filename": "screenshot.png", "image": Image}        # encoded as PNG
## [/codeblock]
## [code]filename[/code] is optional with [code]path[/code]; [code]content_type[/code] is
## always optional (guessed from the file name). On success [code]result.id[/code] is the
## attachment id and [code]result.data[/code] has its [code]filename[/code],
## [code]content_type[/code], [code]size[/code] and [code]sha256[/code].
func upload_attachment(target: String, item_id: String, file: Dictionary) -> XpoFeedbackResult:
	if not target in ATTACHMENT_TARGETS:
		return _invalid("target must be \"feedback\", \"support\" or \"errors\"")
	if item_id.is_empty():
		return _invalid("the item id is empty")
	var prepared := _prepare_attachment(file)
	if prepared.has("error"):
		return _invalid(prepared["error"])
	var path := "/%s/%s/attachments?filename=%s" % [target, item_id.uri_encode(), str(prepared["filename"]).uri_encode()]
	return await _send({
		"method": "POST",
		"url": base_url + "/v1" + path,
		"headers": PackedStringArray([
			"Authorization: Bearer " + _key,
			"Content-Type: " + str(prepared["content_type"]),
			"Accept: application/json",
		]),
		"body": "",
		"raw_body": prepared["data"],
		"timeout": float(_options.get("upload_timeout", 120.0)),
	})


## Guesses a media type from a file name, e.g. "image/png" for "shot.png".
static func content_type_for(filename: String) -> String:
	return _CONTENT_TYPES.get(filename.get_extension().to_lower(), "application/octet-stream")


# Upload each file to the item [param result] created, one at a time (the server counts files
# per item and rate-limits uploads). Failures are recorded on the result; they don't fail it.
func _upload_all(target: String, result: XpoFeedbackResult, files: Variant) -> XpoFeedbackResult:
	if not result.ok or not (files is Array) or files.is_empty() or result.id.is_empty():
		return result
	for file in files:
		var file_name := _attachment_name(file)
		var uploaded := await upload_attachment(target, result.id, file)
		if uploaded.ok:
			result.attachments.append(uploaded.data if uploaded.data is Dictionary else {"id": uploaded.id})
		else:
			result.failed_attachments.append({
				"filename": file_name, "error": uploaded.error, "status": uploaded.status,
				"network_error": uploaded.network_error,
			})
	return result


static func _check_attachments(files: Variant) -> String:
	if not (files is Array):
		return "attachments must be an Array of dictionaries"
	for file in files:
		if not (file is Dictionary) or not (file.has("path") or file.has("data") or file.has("text") or file.has("image")):
			return "each attachment needs \"path\", \"data\", \"text\" or \"image\""
	return ""


static func _attachment_name(file: Variant) -> String:
	if not (file is Dictionary):
		return ""
	var file_name := str(file.get("filename", ""))
	if file_name.is_empty() and file.has("path"):
		file_name = str(file["path"]).get_file()
	return file_name


# Returns {"filename", "content_type", "data": PackedByteArray}, or {"error"}.
static func _prepare_attachment(file: Dictionary) -> Dictionary:
	var file_name := _attachment_name(file)
	if file_name.strip_edges().is_empty():
		return {"error": "an attachment needs a \"filename\""}
	var data := PackedByteArray()
	var guessed := content_type_for(file_name)
	var content_type := str(file.get("content_type", ""))
	if file.has("path"):
		if not FileAccess.file_exists(str(file["path"])):
			return {"error": "could not read %s: file not found" % file["path"]}
		data = FileAccess.get_file_as_bytes(str(file["path"]))
		if data.is_empty() and FileAccess.get_open_error() != OK:
			return {"error": "could not read %s (%s)" % [file["path"], error_string(FileAccess.get_open_error())]}
	elif file.has("data"):
		if not (file["data"] is PackedByteArray):
			return {"error": "\"data\" must be a PackedByteArray"}
		data = file["data"]
	elif file.has("text"):
		data = str(file["text"]).to_utf8_buffer()
		if guessed == "application/octet-stream":
			guessed = "text/plain"
		if guessed.begins_with("text/"):
			guessed += "; charset=utf-8"
	elif file.has("image"):
		if not (file["image"] is Image) or file["image"].is_empty():
			return {"error": "\"image\" must be a non-empty Image"}
		data = file["image"].save_png_to_buffer()
		guessed = "image/png"
	if content_type.is_empty():
		content_type = guessed
	return {"filename": file_name, "content_type": content_type, "data": data}


# ------------------------------------------------------------------ errors

## Record something that happened; the latest ones are sent with the next error report.
func add_breadcrumb(message: String, category := "", level := "", data := {}) -> void:
	if message.is_empty():
		return
	var crumb := {"message": message.left(2000), "timestamp": _now_iso()}
	if not category.is_empty():
		crumb["category"] = category.left(64)
	if not level.is_empty():
		crumb["level"] = level.left(20)
	if not data.is_empty():
		crumb["data"] = data
	_mutex.lock()
	_breadcrumbs.append(crumb)
	var max_crumbs := clampi(int(_options.get("max_breadcrumbs", 50)), 0, 200)
	while _breadcrumbs.size() > max_crumbs:
		_breadcrumbs.pop_front()
	_mutex.unlock()


## Report an error. The current GDScript call stack is attached unless you pass
## [code]stacktrace[/code]. Options: [code]type[/code], [code]stacktrace[/code],
## [code]level[/code] ("fatal", "error", "warning", "info"), [code]fingerprint[/code],
## [code]user[/code], [code]context[/code], [code]metadata[/code], [code]attachments[/code]
## (as in [method send_feedback]; a file that fails is only logged).
## Never fails loudly: on failure it logs a warning and the result is not ok.
func report_error(message: String, options := {}) -> XpoFeedbackResult:
	var stack: Variant = options.get("stacktrace")
	if stack == null:
		stack = format_backtraces(Engine.capture_script_backtraces(false))
	var result := await _send_error(_error_payload(
		options.get("type"), message, stack, options.get("level", "error"), options, _snapshot_breadcrumbs(), _now_iso()))
	var files: Variant = options.get("attachments", [])
	var files_error := _check_attachments(files)
	if not files_error.is_empty():
		push_warning("%s could not attach files to an error report: %s" % [LOG_PREFIX, files_error])
		return result
	await _upload_all("errors", result, files)
	for failed in result.failed_attachments:
		push_warning("%s could not attach %s to an error report: %s" % [LOG_PREFIX, failed["filename"], failed["error"]])
	return result


## Report a notable condition that isn't an error, without a stack trace.
func report_message(message: String, level := "info", options := {}) -> XpoFeedbackResult:
	var opts := options.duplicate()
	opts["level"] = level
	opts["stacktrace"] = ""
	return await report_error(message, opts)


## Formats script backtraces (from [method Engine.capture_script_backtraces] or a [Logger]) as
## one frame per line, skipping this addon's own frames.
static func format_backtraces(backtraces: Array) -> String:
	var languages := PackedStringArray()
	var frames: Array[String] = []
	for bt in backtraces:
		if bt == null:
			continue
		var lines := PackedStringArray()
		for i in bt.get_frame_count():
			var file: String = bt.get_frame_file(i)
			if file.contains(ADDON_DIR):
				continue
			lines.append("at %s (%s:%d)" % [bt.get_frame_function(i), file, bt.get_frame_line(i)])
		if not lines.is_empty():
			languages.append(bt.get_language_name())
			frames.append("\n".join(lines))
	if frames.size() == 1:
		return frames[0]
	# Several languages (e.g. GDScript calling C#): label each part.
	var sections := PackedStringArray()
	for i in frames.size():
		sections.append("--- %s ---\n%s" % [languages[i], frames[i]])
	return "\n".join(sections)


func _send_error(payload: Dictionary) -> XpoFeedbackResult:
	var result := await _request("POST", "/errors", payload)
	if not result.ok:
		push_warning("%s could not report an error: %s" % [LOG_PREFIX, result.error])
	return result


func _error_payload(error_type: Variant, message: Variant, stack: Variant, level: Variant,
		options: Dictionary, breadcrumbs: Array, timestamp: String) -> Dictionary:
	var lvl := str(level).to_lower()
	if not lvl in LEVELS:
		lvl = "error"
	return {
		"type": _non_empty(error_type, 255),
		"message": _non_empty(message, 10000),
		"stacktrace": _non_empty(stack, 200000),
		"level": lvl,
		"fingerprint": _non_empty(options.get("fingerprint"), 255),
		"release": _release if not _release.is_empty() else null,
		"environment": _environment,
		"timestamp": timestamp,
		"breadcrumbs": breadcrumbs,
		"user": _user_for(options),
		"context": _merge_context(options.get("context")),
		"metadata": options.get("metadata", {}),
	}


# Called by the logger, on whatever thread logged. Only cheap, thread-safe work here, and
# nothing that logs: it would come straight back.
func _on_log_error(function: String, file: String, line: int, code: String, rationale: String,
		error_type: int, backtraces: Array) -> void:
	if _closed:
		return
	var message := rationale if not rationale.is_empty() else code
	if message.begins_with(LOG_PREFIX) or code.begins_with(LOG_PREFIX):
		return
	var report := false
	var kind := ""
	match error_type:
		Logger.ERROR_TYPE_SCRIPT:
			report = _capture_script_errors
			kind = "ScriptError"
		Logger.ERROR_TYPE_ERROR:
			report = _capture_engine_errors
			kind = "Error"
	if not report:
		if _log_breadcrumbs:
			var level := "warning" if error_type == Logger.ERROR_TYPE_WARNING else "error"
			add_breadcrumb(message, "log", level)
		return

	var stack := format_backtraces(backtraces)
	if error_type != Logger.ERROR_TYPE_SCRIPT:
		# Where the engine raised it, e.g. "at get_node (scene/main/node.cpp:1975)".
		var origin := "at %s (%s:%d)" % [function, file, line]
		stack = origin if stack.is_empty() else origin + "\n" + stack
	elif stack.is_empty():
		stack = "at %s (%s:%d)" % [function, file, line]
	if not _throttle.allow(kind + "\n" + message + "\n" + stack, Time.get_ticks_msec()):
		return
	var pending := {
		"type": kind,
		"message": message,
		"stacktrace": stack,
		"timestamp": _now_iso(),
		"breadcrumbs": _snapshot_breadcrumbs(),
	}
	_mutex.lock()
	if _pending_errors.size() < 100:
		_pending_errors.append(pending)
	_mutex.unlock()


func _on_log_message(message: String, error: bool) -> void:
	if _closed or not _log_breadcrumbs:
		return
	var text := message.strip_edges(false, true)
	if text.is_empty() or text.begins_with(LOG_PREFIX):
		return
	add_breadcrumb(text, "log", "error" if error else "info")


# ------------------------------------------------------------------ analytics

## Queue an analytics event. Events are sent in batches; never fails loudly.
func track(event_name: String, properties := {}, user_id := "") -> void:
	if not _configured or _closed or event_name.strip_edges().is_empty():
		return
	var uid: Variant = user_id if not user_id.is_empty() else _user.get("id")
	var event := {
		"name": event_name.left(128),
		"timestamp": _now_iso(),
		"anonymous_id": anonymous_id,
		"session_id": session_id,
		"properties": properties,
	}
	if uid != null:
		event["user_id"] = str(uid)
	_queue.append(event)
	if _queue.size() > MAX_QUEUED_EVENTS:
		_queue = _queue.slice(_queue.size() - MAX_QUEUED_EVENTS)
	if _queue.size() >= _batch_size():
		_flush_requested = true
	elif _flush_due_msec < 0:
		_flush_due_msec = Time.get_ticks_msec() + _flush_interval_msec()


## Number of analytics events waiting to be sent.
func queued_events() -> int:
	return _queue.size()


## Send all queued analytics events now. Await it to know they were sent (or kept for later).
func flush() -> void:
	if _flushing:
		# A flush in progress drains the whole queue, including events added meanwhile.
		await _flush_finished
		return
	_flushing = true
	while _configured:
		_flush_requested = false
		_flush_due_msec = -1
		if _queue.is_empty():
			break
		var n := mini(MAX_BATCH, _queue.size())
		var batch := _queue.slice(0, n)
		_queue = _queue.slice(n)
		var result := await _request("POST", "/events", {"events": batch, "context": _merge_context(null)})
		if result.ok:
			continue
		if result.status >= 400 and result.status < 500 and result.status != 429:
			# Rejected outright (e.g. the key lacks "analytics"): retrying won't help.
			push_warning("%s analytics batch rejected: %s" % [LOG_PREFIX, result.error])
			continue
		# Offline: put them back and try again after a while, not on every new event.
		_queue = batch + _queue
		if _queue.size() > MAX_QUEUED_EVENTS:
			_queue = _queue.slice(_queue.size() - MAX_QUEUED_EVENTS)
		_flush_not_before_msec = Time.get_ticks_msec() + _flush_interval_msec()
		_flush_due_msec = _flush_not_before_msec
		break
	_flushing = false
	_flush_finished.emit()


## Flush pending analytics and stop: no more events or automatic reports. Await it before
## [method SceneTree.quit] to send the last events.
func close() -> void:
	_closed = true
	_remove_logger()
	await flush()


# ------------------------------------------------------------------ periodic work

func _pump(now_msec: int) -> void:
	_mutex.lock()
	var errors := _pending_errors
	_pending_errors = []
	_mutex.unlock()
	for e in errors:
		_send_error(_error_payload(e["type"], e["message"], e["stacktrace"], "error", {}, e["breadcrumbs"], e["timestamp"]))
	if _flushing or _queue.is_empty() or now_msec < _flush_not_before_msec:
		return
	if _flush_requested or (_flush_due_msec >= 0 and now_msec >= _flush_due_msec):
		flush()


# ------------------------------------------------------------------ transport

func _request(method: String, path: String, body: Variant) -> XpoFeedbackResult:
	return await _send({
		"method": method,
		"url": base_url + "/v1" + path,
		"headers": PackedStringArray([
			"Authorization: Bearer " + _key,
			"Content-Type: application/json",
			"Accept: application/json",
		]),
		"body": "" if body == null else JSON.stringify(_drop_nulls(body)),
		"timeout": float(_options.get("timeout", 10.0)),
	})


func _send(request: Dictionary) -> XpoFeedbackResult:
	if not _configured:
		return XpoFeedbackResult.failure(
			"not configured: set the key and URL in Project Settings › Xpo Feedback, or call configure()")
	var retries := maxi(0, int(_options.get("retries", 2)))
	var attempt := 0
	while true:
		var response: Variant = await _transport.send(request)
		if not (response is Dictionary):
			response = {"status": 0, "error": "no response"}
		var http_status := int(response.get("status", 0))
		var text := str(response.get("body", ""))
		if http_status >= 200 and http_status < 300:
			return XpoFeedbackResult.success(_parse_json(text), http_status)
		var retryable := http_status == 0 or http_status == 429 or http_status >= 500
		if not retryable or attempt >= retries:
			if http_status == 0:
				return XpoFeedbackResult.failure(
					"Feedback Center unreachable: " + str(response.get("error", "no response")), 0, true)
			return XpoFeedbackResult.failure("%d: %s" % [http_status, describe_error(text)], http_status)
		await get_tree().create_timer(_backoff(attempt) * _backoff_scale, true, false, true).timeout
		attempt += 1
	return null  # Unreachable.


static func _backoff(attempt: int) -> float:
	return minf(4.0, 0.5 * pow(2.0, attempt)) * randf_range(0.8, 1.2)


## Turns an error response into a short message, e.g. "message: String should have at least 1 character".
static func describe_error(body: String) -> String:
	if body.is_empty():
		return "request failed"
	var parsed: Variant = _parse_json(body)
	if parsed is Dictionary and parsed.has("detail"):
		var detail: Variant = parsed["detail"]
		if detail is String:
			return detail
		if detail is Array:
			var parts := PackedStringArray()
			for item in detail:
				if not (item is Dictionary):
					continue
				var loc := PackedStringArray()
				for p in item.get("loc", []):
					if str(p) != "body":
						loc.append(str(p))
				var msg := str(item.get("msg", "invalid"))
				parts.append(".".join(loc) + ": " + msg if not loc.is_empty() else msg)
			if not parts.is_empty():
				return "; ".join(parts)
	return body.left(200)  # Not JSON, e.g. a proxy's HTML error page.


# ------------------------------------------------------------------ helpers

func _is_project_autoload() -> bool:
	return is_inside_tree() and get_parent() == get_tree().root and name == "XpoFeedback"


func _invalid(message: String) -> XpoFeedbackResult:
	push_error("%s %s" % [LOG_PREFIX, message])
	return XpoFeedbackResult.failure(message)


func _user_for(options: Dictionary) -> Variant:
	var user: Variant = options.get("user")
	var cleaned: Dictionary = _clean_user(user) if user is Dictionary else _user
	return cleaned if not cleaned.is_empty() else null


static func _clean_user(user: Dictionary) -> Dictionary:
	var out := {}
	for k in ["id", "email", "name"]:
		var v: Variant = user.get(k)
		if v != null and not str(v).strip_edges().is_empty():
			out[k] = str(v).strip_edges()
	return out


func _merge_context(extra: Variant) -> Dictionary:
	var merged := _context.duplicate()
	var scene := get_tree().current_scene if is_inside_tree() else null
	if scene != null:
		merged["scene"] = scene.scene_file_path if not scene.scene_file_path.is_empty() else str(scene.name)
	if extra is Dictionary:
		merged.merge(extra, true)
	return merged


func _snapshot_breadcrumbs() -> Array:
	_mutex.lock()
	var copy := _breadcrumbs.duplicate(true)
	_mutex.unlock()
	return copy


func _batch_size() -> int:
	return clampi(int(_options.get("batch_size", 20)), 1, MAX_BATCH)


func _flush_interval_msec() -> int:
	return int(maxf(0.1, float(_options.get("flush_interval", 10.0))) * 1000.0)


func _remove_logger() -> void:
	if _logger != null:
		OS.remove_logger(_logger)
		_logger = null


func _default_context() -> Dictionary:
	var ctx := {
		"platform": OS.get_name(),
		"os": (OS.get_name() + " " + OS.get_version()).strip_edges(),
		"locale": OS.get_locale(),
		"godot_version": Engine.get_version_info().get("string", ""),
		"sdk": SDK,
	}
	var app_name := str(ProjectSettings.get_setting("application/config/name", ""))
	if not app_name.is_empty():
		ctx["app_name"] = app_name
	var model := OS.get_model_name()
	if not model.is_empty() and model != "GenericDevice":
		ctx["device_model"] = model
	var processor := OS.get_processor_name()
	if not processor.is_empty():
		ctx["processor"] = processor
	var memory: int = OS.get_memory_info().get("physical", -1)
	if memory > 0:
		ctx["memory_mb"] = int(memory / 1048576.0)
	if DisplayServer.get_name() != "headless":
		ctx["graphics"] = RenderingServer.get_video_adapter_name()
		ctx["renderer"] = RenderingServer.get_current_rendering_method()
		var screen := DisplayServer.screen_get_size()
		ctx["screen"] = "%dx%d" % [screen.x, screen.y]
	return ctx


static func _stored_anonymous_id() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(ANONYMOUS_ID_FILE) == OK:
		var stored := str(cfg.get_value("client", "anonymous_id", ""))
		if not stored.is_empty():
			return stored
	var id := _new_id()
	cfg.set_value("client", "anonymous_id", id)
	cfg.save(ANONYMOUS_ID_FILE)
	return id


static func _new_id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


static func _now_iso() -> String:
	var unix := Time.get_unix_time_from_system()
	var seconds := floori(unix)
	var msec := clampi(int((unix - seconds) * 1000.0), 0, 999)
	return Time.get_datetime_string_from_unix_time(seconds) + ".%03dZ" % msec


## Parses JSON quietly (JSON.parse_string logs an error for bodies that aren't JSON,
## such as a proxy's HTML error page). Returns null when it can't.
static func _parse_json(text: String) -> Variant:
	if text.is_empty():
		return null
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


static func _non_empty(value: Variant, max_length := 0) -> Variant:
	if value == null:
		return null
	var s := str(value)
	if s.is_empty():
		return null
	return s.left(max_length) if max_length > 0 else s


static func _drop_nulls(value: Variant) -> Variant:
	if value is Dictionary:
		var out := {}
		for k in value:
			if value[k] != null:
				out[k] = _drop_nulls(value[k])
		return out
	if value is Array:
		var out := []
		for v in value:
			out.append(_drop_nulls(v))
		return out
	return value
