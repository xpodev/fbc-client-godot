extends RefCounted
## Limits automatic error reports: the same error at most once per window, and at most
## [code]max_per_window[/code] reports in total. A script error raised every frame would
## otherwise send 60 reports a second and exhaust the key's rate limit.
## Thread-safe: errors are captured on whatever thread raised them.

var _max_per_window: int
var _window_msec: int
var _last_seen := {}
var _sent: Array[int] = []
var _mutex := Mutex.new()


func _init(max_per_window: int, window_sec: float) -> void:
	_max_per_window = maxi(0, max_per_window)
	_window_msec = int(window_sec * 1000.0)


func allow(signature: String, now_msec: int) -> bool:
	_mutex.lock()
	while not _sent.is_empty() and now_msec - _sent[0] >= _window_msec:
		_sent.pop_front()
	var allowed := _sent.size() < _max_per_window
	if allowed and _last_seen.has(signature) and now_msec - int(_last_seen[signature]) < _window_msec:
		allowed = false
	if allowed:
		if _last_seen.size() > 1000:
			_last_seen.clear()
		_last_seen[signature] = now_msec
		_sent.append(now_msec)
	_mutex.unlock()
	return allowed
