# Changelog

## 0.2.0

- Attachments: `send_feedback`, `request_support` and `report_error` take an
  `attachments` option (files from `user://` or `res://`, bytes, text, or an `Image`
  sent as PNG), uploaded once the item is sent. The result's `attachments` and
  `failed_attachments` say what happened to each file. New
  `upload_attachment(target, item_id, file)` to attach a file to an item already sent.
  Needs a key with the `attachments` capability.
- Transports receive `raw_body` (a `PackedByteArray`) for uploads.
- New `upload_timeout` option (default 2 minutes).

## 0.1.0

First release.

- `XpoFeedback` autoload, configured from **Project Settings › Xpo Feedback** or `configure()`
- `send_feedback`, `request_support`, `report_error`, `report_message`, `add_breadcrumb`,
  `track`, `flush`, `close` and `get_key_info`; results come back as `XpoFeedbackResult`
- Automatic reporting of script errors, `push_error()` and engine errors, with
  stack traces and recent log lines as breadcrumbs, throttled
- Batched analytics, kept and retried while offline
- `XpoFeedbackButton`: a drop-in feedback form
- Godot 4.5+ on every platform, the web included; no dependencies
