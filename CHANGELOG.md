# Changelog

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
