class_name XpoFeedbackResult
extends RefCounted
## The outcome of a call to the Feedback Center.
##
## GDScript has no exceptions, so every call that talks to the server returns one of these.
## Check [member ok] before using [member id] or [member data].

## Whether the server accepted the request.
var ok := false

## Id of the created ticket or error event; empty when [member ok] is false.
var id := ""

## HTTP status of the last attempt, or 0 when no response was received
## (offline, timeout, invalid arguments, or the client isn't configured).
var status := 0

## Why it failed, for logs; empty when [member ok] is true.
var error := ""

## True when the server couldn't be reached at all (offline, DNS, timeout), after retries.
var network_error := false

## The parsed JSON response body, if any.
var data: Variant = null

## Files stored with the feedback or support request (or error) that was sent: one
## dictionary per file, with [code]id[/code], [code]filename[/code], [code]content_type[/code],
## [code]size[/code] and [code]sha256[/code].
var attachments: Array[Dictionary] = []

## Files that could not be attached: one dictionary per file, with [code]filename[/code],
## [code]error[/code], [code]status[/code] and [code]network_error[/code]. The item itself was
## sent, so these don't make [member ok] false.
var failed_attachments: Array[Dictionary] = []


static func success(response: Variant, http_status: int) -> XpoFeedbackResult:
	var r := XpoFeedbackResult.new()
	r.ok = true
	r.status = http_status
	r.data = response
	if response is Dictionary and response.get("id") != null:
		r.id = str(response["id"])
	return r


static func failure(message: String, http_status := 0, is_network_error := false) -> XpoFeedbackResult:
	var r := XpoFeedbackResult.new()
	r.error = message
	r.status = http_status
	r.network_error = is_network_error
	return r


func _to_string() -> String:
	if ok:
		return "XpoFeedbackResult(ok, id=%s)" % id
	return "XpoFeedbackResult(failed, status=%d, %s)" % [status, error]
