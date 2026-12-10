# Xpo Feedback for Godot

Send **player feedback**, **support requests**, **error reports** and **usage analytics**
from Godot games to the Xpo Feedback Center.

- Godot 4.5 or newer, on every platform: Windows, macOS, Linux, Android, iOS and the web.
  Requests use `HTTPRequest`.
- Pure GDScript, no dependencies. It works in C# projects too.
- A drop-in **feedback form** (`XpoFeedbackButton`), or use your own UI
- Errors are reported automatically, with stack traces and recent log lines
- Reporting never interrupts your game

> Other languages: [Python](https://github.com/xpodev/fbc-client-py) ·
> [TypeScript](https://github.com/xpodev/fbc-client-ts) ·
> [C# / Unity](https://github.com/xpodev/fbc-client-cs)

## Contents

- [Installation](#installation)
- [Quick start](#quick-start)
- [A feedback button](#a-feedback-button)
- [Keys](#keys)
- [Configuration](#configuration)
- [Feedback and support requests](#feedback-and-support-requests)
- [Errors](#errors)
- [Attachments](#attachments)
- [Analytics](#analytics)
- [Results and failures](#results-and-failures)
- [Platforms and threads](#platforms-and-threads)
- [Privacy](#privacy)
- [Limits](#limits)
- [API reference](#api-reference)
- [Development](#development)
- [Versioning](#versioning)

## Installation

1. Download a release, for example
   [v0.2.0](https://github.com/xpodev/fbc-client-godot/archive/refs/tags/v0.2.0.zip), and
   copy its `addons/xpo_feedback` folder into your project's `addons/` folder.
2. Open **Project › Project Settings › Plugins** and enable **Xpo Feedback**.

Enabling the plugin does three things:

- It adds the `XpoFeedback` autoload.
- It adds the **Xpo Feedback** section to Project Settings.
- It turns on `debug/settings/gdscript/always_track_call_stacks`. Without that setting,
  error reports from release builds would have no stack trace.

Always install a release tag (see [CHANGELOG.md](CHANGELOG.md) for the latest), so every
machine gets the same code. Commit the `addons/xpo_feedback` folder with your game.

## Quick start

**Without code:** in **Project Settings › Xpo Feedback › General** (turn on
*Advanced Settings* if you don't see it), fill in:

- **Key:** a public key from the Feedback Center dashboard.
- **Base URL:** the Feedback Center's address, e.g. `https://feedback.xpo.example`.

The autoload configures itself when the game starts.

**With code**, for example to keep the key out of `project.godot`:

```gdscript
func _ready() -> void:
    XpoFeedback.configure({
        "key": "<public key from the Feedback Center dashboard>",
        "base_url": "https://feedback.xpo.example",
    })
```

Then, anywhere:

```gdscript
var result := await XpoFeedback.send_feedback("The boss in level 3 is too hard", {"rating": 3, "category": "idea"})
XpoFeedback.track("level_completed", {"level": 3, "seconds": 184})
```

Errors in exported games are now reported automatically (see [Errors](#errors)). The
release defaults to **Project Settings › Application › Config › Version**.

## A feedback button

### The ready-made one

Add an **XpoFeedbackButton** node (it's a `CanvasLayer`) to your main scene, or to any
scene that is always loaded.

Players get a **Feedback** button in a screen corner and the **F8** key. Both open a form
with:

- a category (Bug / Idea / Other)
- a message
- an optional 1–5 star rating

While the form is open the game is paused (`get_tree().paused`) and the mouse is visible.
Both are restored when it closes. You can configure the labels, categories, corner,
hotkey, rating and pausing in the Inspector. Turn **Show Button** off to open the form
only from your own pause menu:

```gdscript
@export var feedback_button: XpoFeedbackButton

func _on_feedback_menu_item_pressed() -> void:
    feedback_button.open()
```

To add game state to every submission:

```gdscript
feedback_button.before_send.connect(func(feedback: Dictionary) -> void:
    feedback["metadata"]["level"] = LevelManager.current_level_name)
```

The form uses your project's theme. For a form fully in your game's style, build your own:

### Your own UI

Any button works: call the client from its handler.

```gdscript
extends Control

@onready var message: TextEdit = %Message
@onready var rating: SpinBox = %Rating        # 0 = no rating, 1–5
@onready var send_button: Button = %Send
@onready var status: Label = %Status


func _on_send_pressed() -> void:
    send_button.disabled = true
    status.text = "Sending…"
    var result := await XpoFeedback.send_feedback(message.text, {
        "rating": int(rating.value) if rating.value > 0 else null,
        "category": "in-game",
        "metadata": {"level": get_tree().current_scene.name},
    })
    send_button.disabled = false
    if result.ok:
        status.text = "Thanks for your feedback!"
        message.text = ""
    elif result.network_error:
        status.text = "You seem to be offline. Please try again later."
    else:
        status.text = "Couldn't send your feedback. Please try again later."
```

## Keys

Create a key for your game in the Feedback Center dashboard (**Software › your game ›
Create key**).

Games run on players' machines, where anyone can pull strings out of the exported files.
So use a **public** key, never a protected one:

- Public keys are rate limited per player IP (60 requests/min by default).
- Their submissions are marked *Public* (unverified).

A key has fixed **capabilities** (`feedback`, `support`, `errors`, `analytics`). To hide
UI for what the key can't do:

```gdscript
var info := await XpoFeedback.get_key_info()
support_button.visible = info.ok and "support" in info.data.capabilities
```

## Configuration

Pass these to `configure()`. The ones marked ⚙ are also in **Project Settings ›
Xpo Feedback**, which the autoload reads at startup.

| Option | Default | |
|---|---|---|
| `key` ⚙ | (required) | Software key |
| `base_url` ⚙ | (required) | e.g. `https://feedback.xpo.example` |
| `release` ⚙ | `application/config/version` | Sent with errors and as `context.app_version` |
| `environment` ⚙ | `editor` / `development` / `production` | Running from the editor, a debug export, or a release export |
| `context` | | Extra context sent with every report |
| `timeout` | 10 s | Per HTTP attempt |
| `upload_timeout` | 120 s | Per attachment upload attempt |
| `retries` | 2 | Extra attempts on network errors, HTTP 429 and 5xx (0.5 s, 1 s, … up to 4 s) |
| `max_breadcrumbs` | 50 | Kept for the next error report (max 200) |
| `batch_size` ⚙ / `flush_interval` ⚙ | 20 / 10 s | Analytics are sent when either is reached |
| `anonymous_id` | stored in `user://xpo_feedback.cfg` | Stable per install, for counting unique players |
| `capture_script_errors` ⚙ | `true` | Report GDScript runtime errors (debug builds) |
| `capture_engine_errors` ⚙ | `true` | Report `push_error()` and engine errors (e.g. "Node not found") |
| `log_breadcrumbs` ⚙ | `true` | Keep recent log lines (`print`, warnings, errors) as breadcrumbs |
| `capture_in_editor` ⚙ | `false` | Automatic capture when running from the editor (explicit calls always work) |
| `max_automatic_reports_per_minute` | 10 | Caps automatic reports; the same error is sent at most once a minute |
| `transport` | `HTTPRequest` | Replace it for tests or proxies; see `http_transport.gd` |

**Context sent automatically:**

- `platform` (e.g. `Windows`, `Android`, `Web`) and `os`
- `device_model`, `processor`, `memory_mb`, `graphics`, `renderer` and `screen`
- `locale`
- `godot_version`, `app_name`, `app_version` and `sdk`
- `scene`: the current scene when each report is sent

Add your own with the `context` option, `set_context("key", value)`, or the `context` of a
single call.

**The player.** `XpoFeedback.set_user({"id": "steam:7656…", "name": "Dana"})` attaches a
player to everything sent afterwards. `set_user({})` clears it. With a public key the
dashboard shows the player as self-reported.

## Feedback and support requests

```gdscript
# Simple
var result := await XpoFeedback.send_feedback("Love the new map!", {"rating": 5})
print(result.id)   # the new ticket's id

# Everything
await XpoFeedback.send_feedback("Crafting menu is confusing", {
    "category": "ux",
    "rating": 2,
    "user": {"email": "dana@example.com"},
    "metadata": {"inventory_items": 132},
})

# Support requests need a way to reach the player
await XpoFeedback.request_support("Purchase not received", "I bought 500 gems but…", {
    "user": {"email": email_field.text, "name": name_field.text},
    "category": "purchases",
})
```

They appear in the dashboard's **Feedback** and **Support** inboxes. To send a
screenshot, save file or log with them, see [Attachments](#attachments).

## Errors

**Automatic.** The client reports what Godot logs as an error:

- **Script errors** (`capture_script_errors`), such as calling a method on `null` or using
  an invalid index. Godot checks for these only in debug builds: running from the editor,
  or an export with *Export With Debug* on. Release exports skip most of these checks.
- **`push_error()` and engine errors** (`capture_engine_errors`), such as "Node not
  found" or a resource that fails to load. These are reported in release exports too,
  with the GDScript call stack.

Each report includes:

- the stack trace
- the scene and the device
- the last log lines, as breadcrumbs

Warnings and `print()` output are kept as breadcrumbs.

The same error is sent at most once a minute, and at most 10 automatic reports go out per
minute in total. So an error raised every frame doesn't use up the key's rate limit.
Automatic capture is off when running from the editor, unless `capture_in_editor` is set.

The engine itself crashing (a native crash) ends the game before any script runs, so it
can't be reported.

**Manual.**

```gdscript
var data := load_save(slot)
if data == null:
    XpoFeedback.report_error("Save file unreadable", {"type": "SaveError", "metadata": {"slot": slot}})
    show_load_error()

XpoFeedback.report_message("Shader fallback used", "warning")
XpoFeedback.add_breadcrumb("Bought item sword_02", "shop")
```

`report_error` attaches the current call stack. Its options are `type`, `level` (`fatal`,
`error`, `warning`, `info`), `fingerprint` (to group reports your own way), `stacktrace`,
`user`, `context` and `metadata`.

**C# projects.** Unhandled C# exceptions reach Godot's log as errors, so
`capture_engine_errors` reports them, with the C# stack trace when Godot provides one.

## Attachments

Feedback, support requests and error reports can carry files: a screenshot, a save file,
a log, a replay. **The key needs the `attachments` capability**, which is off unless
someone turns it on when creating the key in the dashboard. Without it every upload fails
with 403.

Pass `attachments` and the client uploads each file after the item is sent:

```gdscript
# Take the screenshot before showing the form, so it shows the game, not the form.
var screenshot := get_viewport().get_texture().get_image()

var result := await XpoFeedback.send_feedback(message_edit.text, {
    "attachments": [
        {"filename": "screenshot.png", "image": screenshot},
        {"path": "user://save1.dat"},
        {"filename": "settings.json", "text": JSON.stringify(settings)},
    ],
})
if result.ok and not result.failed_attachments.is_empty():
    status_label.text = "Sent, but some files couldn't be attached."
```

Each file is a dictionary with one of:

| Key | |
|---|---|
| `path` | A file to read, e.g. `user://save1.dat`; its name is the file name unless you give `filename` |
| `data` | A `PackedByteArray` |
| `text` | A `String`, sent as UTF-8 |
| `image` | An `Image`, sent as PNG |

`filename` is required except with `path`. `content_type` is optional: it is guessed from
the file name (`.png`, `.jpg`, `.txt`, `.log`, `.json`, `.zip` and others).

The item is sent first. If it fails, the result fails and no files are sent. Once it is
stored, the files are uploaded one at a time. A file that fails doesn't make the result
fail, because the item itself was sent: `result.attachments` lists the files stored
(`id`, `filename`, `content_type`, `size`, `sha256`) and `result.failed_attachments` the
ones that weren't (`filename`, `error`, `status`, `network_error`). `report_error` takes
`attachments` too, and logs a file that fails as a warning:

```gdscript
XpoFeedback.report_error("Save file failed to load", {
    "attachments": [{"path": "user://save1.dat"}, {"path": "user://logs/godot.log"}],
})
```

To attach a file later, send the item without `attachments` and upload to the id it
returned:

```gdscript
var sent := await XpoFeedback.send_feedback("Crashed after the boss fight")
if sent.ok:
    var uploaded := await XpoFeedback.upload_attachment("feedback", sent.id,
        {"filename": "run-42.replay", "data": replay_bytes})
```

`upload_attachment(target, item_id, file)` takes `"feedback"`, `"support"` or `"errors"`
(with the event id `report_error` returned). Its result's `id` is the attachment's id. Only
the key that sent an item can attach files to it. A dictionary with none of the keys
above, or a file that can't be read, fails the call with status 0 before anything is sent.

The server limits each file to 25 MB, each item to 5 files, and uploads to the first day
after the item was sent (default settings; see [Limits](#limits)). Each upload attempt may
take `upload_timeout` (2 minutes by default). A custom `transport` must send the request's
`raw_body` (a `PackedByteArray`) when it has one.

## Analytics

```gdscript
XpoFeedback.track("level_started", {"level": 4, "difficulty": "hard"})
```

`track` queues the event and returns at once. Events are sent in batches, when
`batch_size` events are waiting or once `flush_interval` has passed. The client also
starts sending when the game goes to the background (mobile).

If the player is offline, events stay queued (up to 10,000) and are retried later. A batch
the server rejects outright is dropped, for example when the key lacks `analytics`.
`await XpoFeedback.flush()` sends everything now.

Events are kept in memory only, so events still queued when the game quits are lost. To
send them, quit through your own code and `await XpoFeedback.close()` first:

```gdscript
func quit_game() -> void:
    await XpoFeedback.close()
    get_tree().quit()
```

The window's close button quits at once, before a request can finish. To send the last
events there too, turn off `get_tree().auto_accept_quit` and call `quit_game()` from
`_notification(NOTIFICATION_WM_CLOSE_REQUEST)`.

## Results and failures

GDScript has no exceptions, so every call that talks to the server returns an
`XpoFeedbackResult`:

| Property | |
|---|---|
| `ok` | The server accepted it |
| `id` | The new ticket's or error event's id |
| `status` | HTTP status, or 0 when there was no response (or the call was invalid or not configured) |
| `network_error` | The server couldn't be reached (offline, DNS, timeout), already retried |
| `error` | Why it failed, for logs |
| `data` | The parsed response |
| `attachments` / `failed_attachments` | What happened to each file sent with the item (see [Attachments](#attachments)) |

| Status | Meaning |
|---|---|
| 0, `network_error` | Offline, timeout, DNS failure (already retried) |
| 0 | Invalid arguments (also logged with `push_error`), or the client isn't configured |
| 401 | Missing, invalid or revoked key |
| 403 | The key lacks the capability, the web origin isn't allowed, or an attachment came more than a day after its item |
| 404 | Attaching to an item that doesn't exist or was sent with another key |
| 409 | The item already has the most attachments allowed |
| 413 | Request, or attached file, too large |
| 422 | Invalid input; `error` names the field |
| 429 | Rate limited (already retried) |
| 5xx | Server problem (already retried) |

`report_error`, `report_message` and `flush` log a warning when they fail, and otherwise
carry on. `track` and `add_breadcrumb` never fail.

## Platforms and threads

- **Call the client from the main thread.** It sends requests with `HTTPRequest` nodes
  and times retries with `SceneTree` timers. Automatic error capture is the exception:
  it works on any thread.
- The client keeps working while the game is paused, and its retry delays ignore
  `Engine.time_scale`.
- **Web exports:** the browser sends an `Origin` header. If the key has *allowed origins*,
  add the origin your game is hosted on. The ingestion API already allows cross-origin
  requests.
- **Android:** turn on the **Internet** permission in the export preset.

## Privacy

The client sends what you pass it, plus the device context listed under
[Configuration](#configuration). It stores one random id in `user://xpo_feedback.cfg`, and
nothing else.

If your game needs consent:

- For analytics, call `track` only after the player agrees.
- For crash reports, turn off `capture_script_errors` until then.
- For anything sent before consent, configure the client from code after the player
  agrees, instead of in Project Settings.

## Limits

The server enforces these (HTTP 422 when exceeded).

| Field | Limit |
|---|---|
| Feedback message | 10,000 characters |
| Support subject / message | 255 / 20,000 characters |
| Category | 64 characters |
| Rating | 1–5 |
| Error message / stack trace | 10,000 / 200,000 characters (the client truncates) |
| Breadcrumbs per report | 200 (the client keeps 50 by default) |
| Events per batch / event name | 100 / 128 characters |
| Attachment size | 25 MB per file (default server setting) |
| Attachments per item | 5 (default server setting) |
| Attaching after sending | Within a day (default server setting) |
| Attachment uploads | 30 per minute per key, and per player's address for public keys (default server setting) |

**Hebrew and other right-to-left text** is sent and stored correctly, and Godot's
controls (the feedback form included) lay it out right to left. Your font needs Hebrew
glyphs. The default font falls back to system fonts on desktop, but on mobile and the web
use a theme font that covers Hebrew.

## API reference

**`XpoFeedbackClient`** (the `XpoFeedback` autoload)

| Member | |
|---|---|
| `configure(options)` / `is_configured()` | Set up the client |
| `send_feedback(message, {rating, category, user, context, metadata, attachments})` | `XpoFeedbackResult` with the ticket id |
| `request_support(subject, message, {user, category, context, metadata, attachments})` | `XpoFeedbackResult` with the ticket id |
| `upload_attachment(target, item_id, file)` | `XpoFeedbackResult` with the attachment id |
| `content_type_for(filename)` (static) | The media type guessed for a file name |
| `get_key_info()` | `XpoFeedbackResult` whose `data` has `application`, `kind` and `capabilities` |
| `report_error(message, {type, level, fingerprint, stacktrace, user, context, metadata, attachments})` | `XpoFeedbackResult` with the event id |
| `report_message(message, level, options)` | Same, without a stack trace |
| `add_breadcrumb(message, category, level, data)` | |
| `track(event_name, properties, user_id)` | Queued |
| `flush()` / `close()` | Await them |
| `set_user(user)` / `set_context(key, value)` | |
| `queued_events()`, `anonymous_id`, `session_id`, `base_url` | |
| `configured` (signal) | Emitted by a successful `configure()` |

The calls that return an `XpoFeedbackResult` are coroutines: `await` them.

**`XpoFeedbackButton`**

- Methods: `open()`, `close()`, `toggle()`, `is_open()`
- Signals: `before_send(feedback)`, `sent(result)`, `opened`, `closed`
- Inspector properties for every label, the categories, the corner, the hotkey, the rating,
  pausing, and `client_path` (to use a client other than the autoload)

## Development

The repository is a Godot project. `example/` is a scene for trying the addon, and
`tests/` holds the tests. Only `addons/xpo_feedback` ships. The other folders are left out
of release archives (`.gitattributes`).

```bash
godot --headless --path . --import                       # once, to build the class cache
godot --headless --path . res://tests/run_tests.tscn     # unit tests (exit code 1 on failure)
FBC_TEST_URL=http://localhost:8000 FBC_TEST_KEY=<key> godot --headless --path . res://tests/run_tests.tscn
```

The live tests need a Feedback Center to talk to. Run one from the (private)
[feedback-center](https://github.com/xpodev/feedback-center) repository, and create a
public key with every capability for `FBC_TEST_KEY`. CI runs the unit tests on Godot 4.5
(the oldest supported version) and 4.7.

## Versioning

Releases are tagged `vX.Y.Z`; see [CHANGELOG.md](CHANGELOG.md). Always install a tag. The
client talks to the Feedback Center's `/v1` API, which only changes in backward-compatible
ways, so older clients keep working against newer servers.

To release:

1. Bump `version` in `addons/xpo_feedback/plugin.cfg` and `XpoFeedbackClient.VERSION`.
2. Add a CHANGELOG entry.
3. Tag the commit `vX.Y.Z`.
