extends Control
## Try the addon: set the key and URL in Project Settings › Xpo Feedback (or below), then run.

@onready var _feedback_button: XpoFeedbackButton = $FeedbackButton
var _log: Label


func _ready() -> void:
	if not XpoFeedback.is_configured():
		# Or configure here instead of in Project Settings:
		# XpoFeedback.configure({"key": "<public key>", "base_url": "http://localhost:8000", "capture_in_editor": true})
		pass

	_feedback_button.before_send.connect(func(feedback: Dictionary) -> void:
		feedback["metadata"]["scene"] = scene_file_path)

	var box := VBoxContainer.new()
	box.position = Vector2(24, 24)
	box.add_theme_constant_override("separation", 8)
	add_child(box)

	var heading := Label.new()
	heading.text = "Xpo Feedback example — press F8 or the corner button for the form"
	box.add_child(heading)

	_add_button(box, "Send feedback from code", _send_feedback)
	_add_button(box, "Open a support request", _request_support)
	_add_button(box, "Track an event", _track)
	_add_button(box, "Report an error", _report_error)
	_add_button(box, "Cause a script error", _cause_script_error)
	_add_button(box, "Check the key", _check_key)

	_log = Label.new()
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log.custom_minimum_size = Vector2(600, 0)
	box.add_child(_log)
	if not XpoFeedback.is_configured():
		_log.text = "Not configured: set the key and URL in Project Settings › Xpo Feedback."


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)


func _send_feedback() -> void:
	var result := await XpoFeedback.send_feedback("Sent from the example scene", {"rating": 4, "category": "test"})
	_log.text = "Feedback: %s" % result


func _request_support() -> void:
	var result := await XpoFeedback.request_support("Example request", "Testing support requests.",
		{"user": {"name": "Example Player", "email": "player@example.com"}})
	_log.text = "Support: %s" % result


func _track() -> void:
	XpoFeedback.track("example_button_pressed", {"button": "track"})
	_log.text = "Queued; %d event(s) waiting. They're sent in batches." % XpoFeedback.queued_events()


func _report_error() -> void:
	var result := await XpoFeedback.report_error("Example error", {"metadata": {"from": "example"}})
	_log.text = "Error report: %s" % result


func _cause_script_error() -> void:
	_log.text = "Script error raised; see the dashboard's Errors page."
	var nothing: Variant = null
	nothing.explode()  # Reported automatically (in the editor only with capture_in_editor).


func _check_key() -> void:
	var result := await XpoFeedback.get_key_info()
	_log.text = "Key: %s" % (result.data if result.ok else result.error)
