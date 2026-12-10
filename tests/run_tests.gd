extends Node
## Headless tests: godot --headless --path . res://tests/run_tests.tscn
## Set FBC_TEST_URL and FBC_TEST_KEY to also run against a real Feedback Center
## (a public key with every capability).

const FakeTransport := preload("res://tests/fake_transport.gd")
const Throttle := preload("res://addons/xpo_feedback/report_throttle.gd")

var _failures := PackedStringArray()
var _current := ""
var _checks := 0


func _ready() -> void:
	var tests := [
		test_send_feedback,
		test_feedback_validation,
		test_request_support,
		test_user_and_context,
		test_not_configured,
		test_retries_then_success,
		test_no_retry_on_422,
		test_network_error,
		test_key_info,
		test_report_error_stack,
		test_report_message,
		test_script_errors_captured,
		test_engine_errors_reported,
		test_engine_errors_can_be_turned_off,
		test_breadcrumbs_from_log,
		test_analytics_batch_size,
		test_analytics_flush_interval,
		test_analytics_rejected_batch_dropped,
		test_analytics_offline_requeued,
		test_close_flushes,
		test_throttle,
		test_describe_error,
		test_upload_attachment,
		test_attachment_kinds,
		test_feedback_with_attachments,
		test_support_with_attachments,
		test_error_with_attachments,
		test_bad_attachments_refused_before_sending,
	]
	for t in tests:
		_current = t.get_method()
		await t.call()
	var live_url := OS.get_environment("FBC_TEST_URL")
	var live_key := OS.get_environment("FBC_TEST_KEY")
	if not live_url.is_empty() and not live_key.is_empty():
		_current = "test_live_server"
		await test_live_server(live_url, live_key)
	else:
		print("(live tests skipped: set FBC_TEST_URL and FBC_TEST_KEY)")

	print("")
	if _failures.is_empty():
		print("All tests passed (%d checks)." % _checks)
		get_tree().quit(0)
	else:
		for f in _failures:
			printerr("FAIL " + f)
		printerr("%d failure(s)." % _failures.size())
		get_tree().quit(1)


# ------------------------------------------------------------------ helpers

func check(condition: bool, what: String) -> void:
	_checks += 1
	if not condition:
		_failures.append("%s: %s" % [_current, what])


func eq(actual: Variant, expected: Variant, what: String) -> void:
	_checks += 1
	if typeof(actual) != typeof(expected) and not (_is_number(actual) and _is_number(expected)):
		_failures.append("%s: %s: expected %s, got %s" % [_current, what, var_to_str(expected), var_to_str(actual)])
	elif actual != expected:
		_failures.append("%s: %s: expected %s, got %s" % [_current, what, var_to_str(expected), var_to_str(actual)])


func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


func make_client(options := {}) -> Array:
	var fake := FakeTransport.new()
	var client := XpoFeedbackClient.new()
	add_child(client)
	var opts := {
		"key": "test-key",
		"base_url": "https://feedback.test/",
		"release": "1.2.3",
		"transport": fake,
		"anonymous_id": "anon-1",
		"capture_in_editor": true,  # The tests run on the editor binary.
	}
	opts.merge(options, true)
	client.configure(opts)
	client._backoff_scale = 0.001
	return [client, fake]


func dispose(client: XpoFeedbackClient) -> void:
	client._closed = true
	client._remove_logger()
	client.queue_free()
	await get_tree().process_frame


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func wait_for(condition: Callable, timeout_sec := 2.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().process_frame
	return condition.call()


func _boom(value: Variant) -> void:
	value.explode()


# ------------------------------------------------------------------ feedback & support

func test_send_feedback() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	var result := await client.send_feedback("הייצוא איטי", {"rating": 3, "category": "ux", "metadata": {"level": 2}})
	check(result.ok, "ok")
	eq(result.id, "00000000-0000-0000-0000-000000000001", "id")
	eq(fake.requests.size(), 1, "one request")
	var request: Dictionary = fake.requests[0]
	eq(request["method"], "POST", "method")
	eq(request["url"], "https://feedback.test/v1/feedback", "url (trailing slash trimmed)")
	check("Authorization: Bearer test-key" in request["headers"], "bearer header")
	check("Content-Type: application/json" in request["headers"], "content type")
	var body: Dictionary = JSON.parse_string(request["body"])
	eq(body["message"], "הייצוא איטי", "Hebrew message")
	eq(body["rating"], 3, "rating")
	eq(body["category"], "ux", "category")
	eq(body["metadata"], {"level": 2.0}, "metadata")
	eq(body["context"]["app_version"], "1.2.3", "app_version")
	eq(body["context"]["sdk"], XpoFeedbackClient.SDK, "sdk")
	eq(body["context"]["godot_version"], Engine.get_version_info()["string"], "godot_version")
	check(body["context"].has("platform"), "platform")
	eq(body["context"]["scene"], "res://tests/run_tests.tscn", "scene")
	check(not body.has("user"), "no user")
	var bare := await client.send_feedback("Plain")
	check(bare.ok, "plain ok")
	var bare_body: Dictionary = JSON.parse_string(fake.requests[1]["body"])
	check(not bare_body.has("rating") and not bare_body.has("category"), "nulls dropped")
	await dispose(client)


func test_feedback_validation() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	var empty := await client.send_feedback("   ")
	check(not empty.ok and not empty.network_error and empty.status == 0, "empty message rejected")
	var bad := await client.send_feedback("x", {"rating": 6})
	check(not bad.ok and bad.error.contains("rating"), "rating 6 rejected")
	eq(fake.requests.size(), 0, "nothing sent")
	await dispose(client)


func test_request_support() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	var result := await client.request_support("Purchase missing", "I bought gems",
		{"user": {"email": "dana@example.com", "name": " Dana ", "id": ""}, "category": "purchases"})
	check(result.ok, "ok")
	var body: Dictionary = fake.bodies("/support")[0]
	eq(body["subject"], "Purchase missing", "subject")
	eq(body["user"], {"email": "dana@example.com", "name": "Dana"}, "user cleaned")
	eq(body["category"], "purchases", "category")
	var missing := await client.request_support("", "x")
	check(not missing.ok, "empty subject rejected")
	await dispose(client)


func test_user_and_context() -> void:
	var made := make_client({"context": {"store": "steam"}})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	client.set_user({"id": "steam:1", "name": "Dana"})
	client.set_context("difficulty", "hard")
	client.set_context("store", null)
	await client.send_feedback("hi", {"context": {"level": 3}})
	var body: Dictionary = fake.bodies("/feedback")[0]
	eq(body["user"], {"id": "steam:1", "name": "Dana"}, "user")
	eq(body["context"]["difficulty"], "hard", "set_context")
	check(not body["context"].has("store"), "set_context(null) removes")
	eq(body["context"]["level"], 3, "per-call context")
	client.set_user({})
	await client.send_feedback("again")
	check(not fake.bodies("/feedback")[1].has("user"), "user cleared")
	await dispose(client)


func test_not_configured() -> void:
	var client := XpoFeedbackClient.new()
	add_child(client)
	check(not client.is_configured(), "not configured")
	var result := await client.send_feedback("hi")
	check(not result.ok and result.error.contains("not configured"), "fails clearly")
	client.track("ignored")
	eq(client.queued_events(), 0, "track ignored")
	await dispose(client)


func test_retries_then_success() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 500, "body": ""}, {"status": 429, "body": ""}, FakeTransport.OK_RESPONSE]
	var result := await client.send_feedback("hi")
	check(result.ok, "ok after retries")
	eq(fake.requests.size(), 3, "three attempts")
	await dispose(client)


func test_no_retry_on_422() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 422, "body": "{\"detail\": [{\"loc\": [\"body\", \"message\"], \"msg\": \"String should have at most 10000 characters\"}]}"}]
	var result := await client.send_feedback("hi")
	check(not result.ok, "failed")
	eq(result.status, 422, "status")
	eq(result.error, "422: message: String should have at most 10000 characters", "error text")
	eq(fake.requests.size(), 1, "no retry")
	await dispose(client)


func test_network_error() -> void:
	var made := make_client({"retries": 1})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 0, "error": "could not connect"}, {"status": 0, "error": "could not connect"}]
	var result := await client.send_feedback("hi")
	check(not result.ok and result.network_error, "network error")
	eq(result.status, 0, "status 0")
	check(result.error.contains("could not connect"), "reason kept")
	eq(fake.requests.size(), 2, "retried once")
	await dispose(client)


func test_key_info() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 200, "body": "{\"key_id\": \"k\", \"application\": \"game\", \"application_name\": \"Game\", \"customer\": null, \"kind\": \"public\", \"capabilities\": [\"feedback\", \"errors\"]}"}]
	var result := await client.get_key_info()
	check(result.ok, "ok")
	eq(fake.requests[0]["method"], "GET", "GET")
	eq(fake.requests[0]["url"], "https://feedback.test/v1/key", "url")
	check("errors" in result.data.capabilities and not "support" in result.data.capabilities, "capabilities")
	await dispose(client)


# ------------------------------------------------------------------ errors

func test_report_error_stack() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	client.add_breadcrumb("Bought sword", "shop", "info", {"price": 10})
	var result := await client.report_error("Save failed", {"type": "SaveError", "metadata": {"slot": 2}, "fingerprint": "save"})
	check(result.ok, "ok")
	var body: Dictionary = fake.bodies("/errors")[0]
	eq(body["type"], "SaveError", "type")
	eq(body["message"], "Save failed", "message")
	eq(body["level"], "error", "level")
	eq(body["release"], "1.2.3", "release")
	eq(body["environment"], "editor", "environment")
	eq(body["fingerprint"], "save", "fingerprint")
	check(str(body["stacktrace"]).contains("test_report_error_stack (res://tests/run_tests.gd:"), "caller in stack: %s" % body["stacktrace"])
	check(not str(body["stacktrace"]).contains("addons/xpo_feedback"), "addon frames skipped")
	eq(body["breadcrumbs"].size(), 1, "one breadcrumb")
	eq(body["breadcrumbs"][0]["message"], "Bought sword", "breadcrumb message")
	eq(body["breadcrumbs"][0]["category"], "shop", "breadcrumb category")
	check(str(body["timestamp"]).ends_with("Z") and str(body["timestamp"]).length() == 24, "ISO timestamp: %s" % body["timestamp"])
	await dispose(client)


func test_report_message() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	await client.report_message("Shader fallback used", "warning")
	var body: Dictionary = fake.bodies("/errors")[0]
	eq(body["level"], "warning", "level")
	check(not body.has("stacktrace"), "no stack")
	await dispose(client)


func test_script_errors_captured() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	print("before the error")
	for i in 3:
		_boom(null)  # The same error again within a minute is throttled.
	await wait_for(func() -> bool: return fake.bodies("/errors").size() >= 1)
	await frames(5)
	var reports: Array = fake.bodies("/errors")
	eq(reports.size(), 1, "one report (second throttled)")
	if reports.size() > 0:
		var body: Dictionary = reports[0]
		eq(body["type"], "ScriptError", "type")
		check(str(body["message"]).contains("explode"), "message: %s" % body["message"])
		check(str(body["stacktrace"]).begins_with("at _boom (res://tests/run_tests.gd:"), "stack: %s" % body["stacktrace"])
		check(str(body["stacktrace"]).contains("test_script_errors_captured"), "caller frame")
		var crumbs: Array = body["breadcrumbs"].map(func(b: Dictionary) -> String: return b["message"])
		check("before the error" in crumbs, "print() is a breadcrumb: %s" % [crumbs])
	await dispose(client)


func test_engine_errors_reported() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	get_node_or_null("Missing")  # No error: the _or_null variant is quiet.
	get_node("Missing")
	push_error("Inventory out of sync")
	await wait_for(func() -> bool: return fake.bodies("/errors").size() >= 2)
	var reports: Array = fake.bodies("/errors")
	eq(reports.size(), 2, "both reported")
	if reports.size() == 2:
		eq(reports[0]["type"], "Error", "type")
		check(str(reports[0]["message"]).begins_with("Node not found"), "message: %s" % reports[0]["message"])
		check(str(reports[0]["stacktrace"]).begins_with("at get_node (scene/main/node.cpp:"), "engine origin: %s" % reports[0]["stacktrace"])
		check(str(reports[0]["stacktrace"]).contains("res://tests/run_tests.gd"), "script frame")
		eq(reports[1]["message"], "Inventory out of sync", "push_error message")
	await dispose(client)


func test_engine_errors_can_be_turned_off() -> void:
	var made := make_client({"capture_engine_errors": false})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	push_error("an engine-style error")
	await frames(3)
	eq(fake.bodies("/errors").size(), 0, "not reported")
	await client.report_error("later")
	var crumbs: Array = fake.bodies("/errors")[0]["breadcrumbs"]
	check(crumbs.any(func(b: Dictionary) -> bool: return b["message"] == "an engine-style error" and b["level"] == "error"), "kept as a breadcrumb")
	await dispose(client)


func test_breadcrumbs_from_log() -> void:
	var made := make_client({"max_breadcrumbs": 3})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	print("one")
	print("two")
	push_warning("three")
	printerr("four")
	print(XpoFeedbackClient.LOG_PREFIX + " own message")
	await client.report_message("check")
	var crumbs: Array = fake.bodies("/errors")[0]["breadcrumbs"]
	var messages: Array = crumbs.map(func(b: Dictionary) -> String: return b["message"])
	eq(messages, ["two", "three", "four"], "last three, own messages skipped")
	eq(crumbs[1]["level"], "warning", "warning level")
	eq(crumbs[2]["level"], "error", "printerr level")
	await dispose(client)


# ------------------------------------------------------------------ analytics

func test_analytics_batch_size() -> void:
	var made := make_client({"batch_size": 3})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	client.set_user({"id": "player-7"})
	client.track("a", {"n": 1})
	client.track("b")
	eq(client.queued_events(), 2, "queued")
	await frames(3)
	eq(fake.requests.size(), 0, "not yet")
	client.track("c", {}, "other-user")
	await wait_for(func() -> bool: return fake.requests.size() >= 1)
	await wait_for(func() -> bool: return client.queued_events() == 0)
	var batches: Array = fake.bodies("/events")
	eq(batches.size(), 1, "one batch")
	var events: Array = batches[0]["events"]
	eq(events.size(), 3, "three events")
	eq(events[0]["name"], "a", "name")
	eq(events[0]["properties"], {"n": 1.0}, "properties (JSON numbers are floats)")
	eq(events[0]["anonymous_id"], "anon-1", "anonymous id")
	eq(events[0]["session_id"], client.session_id, "session id")
	eq(events[0]["user_id"], "player-7", "user id from set_user")
	eq(events[2]["user_id"], "other-user", "explicit user id")
	check(batches[0]["context"].has("platform"), "batch context")
	await dispose(client)


func test_analytics_flush_interval() -> void:
	var made := make_client({"flush_interval": 0.2})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	client.track("lonely")
	await frames(2)
	eq(fake.requests.size(), 0, "waits for the interval")
	var sent := await wait_for(func() -> bool: return fake.requests.size() >= 1, 2.0)
	check(sent, "sent after the interval")
	await dispose(client)


func test_analytics_rejected_batch_dropped() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 403, "body": "{\"detail\": \"Key lacks capability: analytics\"}"}]
	client.track("x")
	await client.flush()
	eq(client.queued_events(), 0, "dropped")
	eq(fake.requests.size(), 1, "not retried")
	await dispose(client)


func test_analytics_offline_requeued() -> void:
	var made := make_client({"retries": 0, "flush_interval": 0.3})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 0, "error": "offline"}]
	client.track("x")
	client.track("y")
	await client.flush()
	eq(client.queued_events(), 2, "kept")
	await frames(3)
	eq(fake.requests.size(), 1, "no immediate retry")
	await wait_for(func() -> bool: return client.queued_events() == 0, 3.0)
	eq(fake.requests.size(), 2, "retried later")
	eq(fake.bodies("/events")[1]["events"].map(func(e: Dictionary) -> String: return e["name"]), ["x", "y"], "order kept")
	await dispose(client)


func test_close_flushes() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	client.track("last")
	await client.close()
	eq(fake.bodies("/events").size(), 1, "flushed on close")
	client.track("after close")
	eq(client.queued_events(), 0, "closed")
	await dispose(client)


func test_throttle() -> void:
	var t := Throttle.new(2, 60.0)
	check(t.allow("a", 0), "first a")
	check(not t.allow("a", 1000), "same a within a minute")
	check(t.allow("b", 2000), "b")
	check(not t.allow("c", 3000), "total cap")
	check(t.allow("c", 61000), "window passed")
	check(t.allow("a", 62000), "a again after a minute")


func test_describe_error() -> void:
	eq(XpoFeedbackClient.describe_error(""), "request failed", "empty")
	eq(XpoFeedbackClient.describe_error("{\"detail\": \"Invalid key\"}"), "Invalid key", "string detail")
	eq(XpoFeedbackClient.describe_error("<html>Bad gateway</html>"), "<html>Bad gateway</html>", "not JSON")


# ------------------------------------------------------------------ attachments

const STORED := "{\"id\": \"att-1\", \"filename\": \"run.replay\", \"content_type\": \"application/octet-stream\", \"size\": 3, \"sha256\": \"00\"}"


func test_upload_attachment() -> void:
	var made := make_client({"upload_timeout": 60.0})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 201, "body": STORED}]
	var bytes := PackedByteArray([0, 1, 2])
	var result := await client.upload_attachment("feedback", "item-1", {"filename": "run 42.replay", "data": bytes})
	check(result.ok, "ok: %s" % result)
	eq(result.id, "att-1", "attachment id")
	eq(result.data["size"], 3, "size")
	var request: Dictionary = fake.requests[0]
	eq(request["method"], "POST", "method")
	eq(request["url"], "https://feedback.test/v1/feedback/item-1/attachments?filename=run%2042.replay", "url")
	eq(request["raw_body"], bytes, "raw body")
	check("Content-Type: application/octet-stream" in request["headers"], "content type")
	check("Authorization: Bearer test-key" in request["headers"], "bearer header")
	eq(request["timeout"], 60.0, "upload timeout")
	fake.responses = [{"status": 409, "body": "{\"detail\": \"An item can have at most 5 attachments\"}"}]
	var full := await client.upload_attachment("errors", "ev-1", {"filename": "a.log", "text": "x"})
	check(not full.ok and full.status == 409, "409 reported")
	var bad := await client.upload_attachment("tickets", "x", {"filename": "a", "text": "x"})
	check(not bad.ok and bad.error.contains("target"), "unknown target refused")
	eq(fake.requests.size(), 2, "nothing sent for a bad target")
	await dispose(client)


func test_attachment_kinds() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	await client.upload_attachment("support", "t", {"filename": "notes.txt", "text": "שלום"})
	check("Content-Type: text/plain; charset=utf-8" in fake.requests[0]["headers"], "text content type")
	eq(fake.requests[0]["raw_body"], "שלום".to_utf8_buffer(), "text as UTF-8")
	await client.upload_attachment("support", "t", {"filename": "state.json", "text": "{}"})
	check("Content-Type: application/json" in fake.requests[1]["headers"], "json keeps its type")
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	image.fill(Color.RED)
	await client.upload_attachment("feedback", "f", {"filename": "screenshot.png", "image": image})
	check("Content-Type: image/png" in fake.requests[2]["headers"], "image content type")
	var png: PackedByteArray = fake.requests[2]["raw_body"]
	eq(png.slice(1, 4).get_string_from_ascii(), "PNG", "image encoded as PNG")
	var path := "user://xpo_test_save.dat"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([7, 8]))
	f.close()
	await client.upload_attachment("feedback", "f", {"path": path})
	check(fake.requests[3]["url"].ends_with("?filename=xpo_test_save.dat"), "file name from the path")
	eq(fake.requests[3]["raw_body"], PackedByteArray([7, 8]), "file bytes")
	DirAccess.remove_absolute(path)
	await client.upload_attachment("feedback", "f", {"filename": "custom.bin", "content_type": "application/x-test", "data": PackedByteArray([1])})
	check("Content-Type: application/x-test" in fake.requests[4]["headers"], "explicit content type")
	var missing := await client.upload_attachment("feedback", "f", {"path": "user://does-not-exist.sav"})
	check(not missing.ok and missing.error.contains("not found"), "missing file reported")
	eq(fake.requests.size(), 5, "nothing sent for a missing file")
	eq(XpoFeedbackClient.content_type_for("Shot.JPG"), "image/jpeg", "type guess ignores case")
	await dispose(client)


func test_feedback_with_attachments() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [
		{"status": 201, "body": "{\"id\": \"fb-1\"}"},
		{"status": 201, "body": STORED},
		{"status": 403, "body": "{\"detail\": \"This key does not have the 'attachments' capability\"}"},
	]
	var result := await client.send_feedback("Crashed", {"attachments": [
		{"filename": "run.replay", "data": PackedByteArray([1, 2, 3])},
		{"filename": "b.log", "text": "x"},
	]})
	check(result.ok, "feedback still ok")
	eq(result.id, "fb-1", "ticket id")
	eq(result.attachments.size(), 1, "one stored")
	eq(result.attachments[0]["filename"], "run.replay", "stored file")
	eq(result.failed_attachments.size(), 1, "one failed")
	eq(result.failed_attachments[0]["filename"], "b.log", "failed file")
	eq(result.failed_attachments[0]["status"], 403, "failed status")
	eq(fake.requests[1]["url"], "https://feedback.test/v1/feedback/fb-1/attachments?filename=run.replay", "first upload")
	eq(fake.requests[2]["url"], "https://feedback.test/v1/feedback/fb-1/attachments?filename=b.log", "second upload")
	# The feedback fails: no uploads.
	fake.responses = [{"status": 422, "body": "{\"detail\": \"bad\"}"}]
	var failed := await client.send_feedback("x", {"attachments": [{"filename": "a", "text": "a"}]})
	check(not failed.ok, "feedback failed")
	eq(fake.requests.size(), 4, "no upload after a failed send")
	await dispose(client)


func test_support_with_attachments() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 201, "body": "{\"id\": \"t-9\"}"}, {"status": 201, "body": STORED}]
	var result := await client.request_support("Lost save", "Help", {"attachments": [{"filename": "save.dat", "data": PackedByteArray([9])}]})
	check(result.ok and result.failed_attachments.is_empty(), "ok")
	eq(fake.requests[1]["url"], "https://feedback.test/v1/support/t-9/attachments?filename=save.dat", "upload url")
	await dispose(client)


func test_error_with_attachments() -> void:
	var made := make_client({"retries": 0})
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	fake.responses = [{"status": 201, "body": "{\"id\": \"ev-7\", \"group_id\": \"g\"}"}, {"status": 413, "body": "{\"detail\": \"too big\"}"}]
	var result := await client.report_error("Boom", {"attachments": [{"filename": "game.log", "text": "log"}]})
	check(result.ok, "error still ok")
	eq(result.id, "ev-7", "event id")
	eq(fake.requests[1]["url"], "https://feedback.test/v1/errors/ev-7/attachments?filename=game.log", "upload url")
	eq(result.failed_attachments.size(), 1, "failure recorded")
	await dispose(client)


func test_bad_attachments_refused_before_sending() -> void:
	var made := make_client()
	var client: XpoFeedbackClient = made[0]
	var fake = made[1]
	var r1 := await client.send_feedback("x", {"attachments": ["user://save.dat"]})
	check(not r1.ok and r1.error.contains("attachment"), "string refused")
	var r2 := await client.request_support("s", "m", {"attachments": [{"filename": "a"}]})
	check(not r2.ok, "dictionary without content refused")
	eq(fake.requests.size(), 0, "nothing sent")
	await dispose(client)


# ------------------------------------------------------------------ live

func test_live_server(url: String, key: String) -> void:
	var client := XpoFeedbackClient.new()
	add_child(client)
	client.configure({"key": key, "base_url": url, "release": "live-test", "capture_in_editor": true})
	var info := await client.get_key_info()
	check(info.ok, "key info: %s" % info)
	if info.ok:
		for cap in ["feedback", "support", "errors", "analytics", "attachments"]:
			check(cap in info.data.capabilities, "key has %s (create it with every capability)" % cap)
	var fb := await client.send_feedback("בדיקה חיה מגודו ✓", {"rating": 5, "category": "test"})
	check(fb.ok and fb.id.length() == 36, "feedback: %s" % fb)
	var sp := await client.request_support("Live test", "From the Godot client", {"user": {"email": "player@example.com"}})
	check(sp.ok, "support: %s" % sp)
	var er := await client.report_error("Live test error", {"type": "LiveTestError"})
	check(er.ok and er.data.has("group_id"), "error: %s" % er)
	var with_file := await client.send_feedback("With a file", {"attachments": [{"filename": "notes.txt", "text": "שלום"}]})
	check(with_file.ok and with_file.attachments.size() == 1 and with_file.failed_attachments.is_empty(),
		"attachment: %s %s" % [with_file, with_file.failed_attachments])
	client.track("live_test", {"godot": Engine.get_version_info()["string"]})
	await client.flush()
	eq(client.queued_events(), 0, "events sent")
	var bad := await client.send_feedback("x".repeat(10001))
	eq(bad.status, 422, "server validation")
	print("live: feedback %s, support %s, error %s" % [fb.id, sp.id, er.id])
	await dispose(client)
