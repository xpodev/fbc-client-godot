extends RefCounted
## Records requests and answers from a script, one response per request.

const OK_RESPONSE := {"status": 200, "body": "{\"id\": \"00000000-0000-0000-0000-000000000001\"}"}

var requests: Array[Dictionary] = []
var responses: Array = []


func send(request: Dictionary) -> Dictionary:
	requests.append(request)
	await Engine.get_main_loop().process_frame
	if responses.is_empty():
		return OK_RESPONSE
	return responses.pop_front()


func bodies(path: String) -> Array:
	var out := []
	for r in requests:
		if str(r["url"]).ends_with(path):
			out.append(JSON.parse_string(r["body"]) if not str(r["body"]).is_empty() else null)
	return out
