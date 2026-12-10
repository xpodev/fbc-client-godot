@tool
extends EditorPlugin
## Registers the XpoFeedback autoload and its settings under Project Settings › Xpo Feedback.

const AUTOLOAD := "XpoFeedback"
const TRACK_CALL_STACKS := "debug/settings/gdscript/always_track_call_stacks"

const SETTINGS := [
	{"name": "xpo_feedback/general/key", "type": TYPE_STRING, "default": "",
		"hint": PROPERTY_HINT_PLACEHOLDER_TEXT, "hint_string": "Public key from the Feedback Center dashboard"},
	{"name": "xpo_feedback/general/base_url", "type": TYPE_STRING, "default": "",
		"hint": PROPERTY_HINT_PLACEHOLDER_TEXT, "hint_string": "https://feedback.xpo.example"},
	{"name": "xpo_feedback/general/release", "type": TYPE_STRING, "default": "",
		"hint": PROPERTY_HINT_PLACEHOLDER_TEXT, "hint_string": "Default: application/config/version"},
	{"name": "xpo_feedback/general/environment", "type": TYPE_STRING, "default": "",
		"hint": PROPERTY_HINT_PLACEHOLDER_TEXT, "hint_string": "Default: editor / development / production"},
	{"name": "xpo_feedback/errors/capture_script_errors", "type": TYPE_BOOL, "default": true},
	{"name": "xpo_feedback/errors/capture_engine_errors", "type": TYPE_BOOL, "default": true},
	{"name": "xpo_feedback/errors/log_breadcrumbs", "type": TYPE_BOOL, "default": true},
	{"name": "xpo_feedback/errors/capture_in_editor", "type": TYPE_BOOL, "default": false},
	{"name": "xpo_feedback/analytics/batch_size", "type": TYPE_INT, "default": 20,
		"hint": PROPERTY_HINT_RANGE, "hint_string": "1,100"},
	{"name": "xpo_feedback/analytics/flush_interval", "type": TYPE_FLOAT, "default": 10.0,
		"hint": PROPERTY_HINT_RANGE, "hint_string": "1,300,0.5,suffix:s"},
]


func _enter_tree() -> void:
	for setting in SETTINGS:
		_add_setting(setting)


func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, get_script().resource_path.get_base_dir().path_join("feedback_client.gd"))
	# Exported release builds only record GDScript call stacks when this is on; without it,
	# error reports from players would have no stack trace.
	if not ProjectSettings.get_setting(TRACK_CALL_STACKS, false):
		ProjectSettings.set_setting(TRACK_CALL_STACKS, true)
		print_rich("[b]Xpo Feedback:[/b] turned on %s so error reports from release builds include stack traces." % TRACK_CALL_STACKS)
	ProjectSettings.save()


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD)


func _add_setting(setting: Dictionary) -> void:
	var setting_name: String = setting["name"]
	if not ProjectSettings.has_setting(setting_name):
		ProjectSettings.set_setting(setting_name, setting["default"])
	ProjectSettings.set_initial_value(setting_name, setting["default"])
	ProjectSettings.set_as_basic(setting_name, true)
	var info := {"name": setting_name, "type": setting["type"]}
	if setting.has("hint"):
		info["hint"] = setting["hint"]
		info["hint_string"] = setting["hint_string"]
	ProjectSettings.add_property_info(info)
