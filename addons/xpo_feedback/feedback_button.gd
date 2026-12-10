@icon("res://addons/xpo_feedback/icon.svg")
class_name XpoFeedbackButton
extends CanvasLayer
## A drop-in "Feedback" button and form. Add it to any scene (or your main scene); it builds
## its own UI, so it needs no extra scene or theme. Players open it with the corner button or
## the hotkey; your own pause menu can call [method open].
## [br][br]
## It's meant to get you going. For a form in your game's style, build it with your own
## controls and call [code]XpoFeedback.send_feedback[/code]; see the README.

## Emitted just before sending. Change the dictionary ([code]message[/code],
## [code]category[/code], [code]rating[/code], [code]metadata[/code]) to add game state.
signal before_send(feedback: Dictionary)

## Emitted after a send attempt, successful or not.
signal sent(result: XpoFeedbackResult)

signal opened
signal closed

enum Corner { TOP_LEFT, TOP_RIGHT, BOTTOM_LEFT, BOTTOM_RIGHT }

@export_group("Button")
## Show the corner button. Turn off to open the form only from your own menu or the hotkey.
@export var show_button := true:
	set(value):
		show_button = value
		if _button != null:
			_button.visible = value
@export var corner := Corner.BOTTOM_RIGHT
@export var button_label := "Feedback"
## Key that opens and closes the form (KEY_NONE to disable).
@export var hotkey: Key = KEY_F8

@export_group("Form")
@export var title := "Send feedback"
@export_multiline var prompt := "What do you think? Tell us about bugs, ideas, or anything else."
## Shown as choices and sent as the feedback category (lowercased).
@export var categories: PackedStringArray = ["Bug", "Idea", "Other"]
@export var ask_for_rating := true
@export var rating_prompt := "Your rating (optional)"
@export var send_label := "Send"
@export var cancel_label := "Cancel"
@export var sending_message := "Sending…"
@export var thanks_message := "Thanks! Your feedback was sent."
@export var failed_message := "Couldn't send your feedback. Please try again later."
@export var empty_message := "Please write a message first."

@export_group("Behavior")
## Pause the scene tree while the form is open.
@export var pause_game_while_open := true
## The client to send with. Empty: the XpoFeedback autoload.
@export var client_path: NodePath

var _button: Button
var _backdrop: ColorRect
var _panel: PanelContainer
var _category: OptionButton
var _message: TextEdit
var _rating_buttons: Array[Button] = []
var _rating := 0
var _status: Label
var _send: Button
var _cancel: Button
var _is_open := false
var _saved_paused := false
var _saved_mouse_mode := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


## Open the form.
func open() -> void:
	if _is_open:
		return
	_is_open = true
	_saved_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if pause_game_while_open:
		_saved_paused = get_tree().paused
		get_tree().paused = true
	_set_status("")
	_set_busy(false)
	_backdrop.visible = true
	_button.visible = false
	_message.grab_focus()
	opened.emit()


## Close the form, keeping what was typed.
func close() -> void:
	if not _is_open:
		return
	_is_open = false
	_backdrop.visible = false
	_button.visible = show_button
	if pause_game_while_open:
		get_tree().paused = _saved_paused
	Input.mouse_mode = _saved_mouse_mode
	closed.emit()


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func is_open() -> bool:
	return _is_open


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if hotkey != KEY_NONE and key.keycode == hotkey:
		toggle()
		get_viewport().set_input_as_handled()
	elif _is_open and key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _client() -> XpoFeedbackClient:
	var node := get_node_or_null(client_path) if not client_path.is_empty() else get_node_or_null("/root/XpoFeedback")
	return node as XpoFeedbackClient


func _submit() -> void:
	var text := _message.text.strip_edges()
	if text.is_empty():
		_set_status(empty_message)
		return
	var client := _client()
	if client == null:
		push_error("%s no client: enable the Xpo Feedback plugin or set client_path" % XpoFeedbackClient.LOG_PREFIX)
		_set_status(failed_message)
		return
	var feedback := {
		"message": text,
		"category": categories[_category.selected].to_lower() if _category.selected >= 0 else "",
		"rating": _rating if _rating > 0 else null,
		"metadata": {},
	}
	before_send.emit(feedback)
	_set_busy(true)
	_set_status(sending_message)
	var result := await client.send_feedback(feedback["message"], {
		"category": feedback["category"],
		"rating": feedback["rating"],
		"metadata": feedback["metadata"],
	})
	_set_busy(false)
	sent.emit(result)
	if not result.ok:
		_set_status(failed_message)
		return
	_set_status(thanks_message)
	_message.text = ""
	_set_rating(0)
	await get_tree().create_timer(1.5, true, false, true).timeout
	if _is_open:
		close()


func _set_status(text: String) -> void:
	_status.text = text
	_status.visible = not text.is_empty()


func _set_busy(busy: bool) -> void:
	_send.disabled = busy
	_message.editable = not busy


func _set_rating(value: int) -> void:
	_rating = 0 if value == _rating else value  # Clicking the current rating clears it.
	for i in _rating_buttons.size():
		_rating_buttons[i].text = "★" if i < _rating else "☆"


# ------------------------------------------------------------------ UI

func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_button = Button.new()
	_button.text = button_label
	_button.visible = show_button
	_button.pressed.connect(open)
	root.add_child(_button)
	var presets := {
		Corner.TOP_LEFT: Control.PRESET_TOP_LEFT,
		Corner.TOP_RIGHT: Control.PRESET_TOP_RIGHT,
		Corner.BOTTOM_LEFT: Control.PRESET_BOTTOM_LEFT,
		Corner.BOTTOM_RIGHT: Control.PRESET_BOTTOM_RIGHT,
	}
	_button.set_anchors_and_offsets_preset(presets[corner], Control.PRESET_MODE_MINSIZE, 12)
	_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN if corner in [Corner.TOP_RIGHT, Corner.BOTTOM_RIGHT] else Control.GROW_DIRECTION_END
	_button.grow_vertical = Control.GROW_DIRECTION_BEGIN if corner in [Corner.BOTTOM_LEFT, Corner.BOTTOM_RIGHT] else Control.GROW_DIRECTION_END

	# Dims the game and keeps clicks from reaching it while the form is open.
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0, 0, 0, 0.6)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.visible = false
	root.add_child(_backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.add_child(center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(440, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.14, 0.16)
	style.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)

	var title_label := Label.new()
	title_label.text = title
	title_label.add_theme_font_size_override("font_size", 20)
	box.add_child(title_label)

	var prompt_label := Label.new()
	prompt_label.text = prompt
	prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(prompt_label)

	_category = OptionButton.new()
	for c in categories:
		_category.add_item(c)
	_category.visible = not categories.is_empty()
	box.add_child(_category)

	_message = TextEdit.new()
	_message.custom_minimum_size = Vector2(0, 140)
	_message.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.add_child(_message)

	if ask_for_rating:
		var rating_row := HBoxContainer.new()
		var rating_label := Label.new()
		rating_label.text = rating_prompt
		rating_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rating_row.add_child(rating_label)
		for i in 5:
			var star := Button.new()
			star.flat = true
			star.text = "☆"
			star.tooltip_text = str(i + 1)
			star.add_theme_font_size_override("font_size", 22)
			star.pressed.connect(_set_rating.bind(i + 1))
			_rating_buttons.append(star)
			rating_row.add_child(star)
		box.add_child(rating_row)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	box.add_child(_status)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	_cancel = Button.new()
	_cancel.text = cancel_label
	_cancel.pressed.connect(close)
	actions.add_child(_cancel)
	_send = Button.new()
	_send.text = send_label
	_send.pressed.connect(_submit)
	actions.add_child(_send)
	box.add_child(actions)
