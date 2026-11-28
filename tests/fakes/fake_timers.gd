extends RefCounted
## Fake timers for a BleLink's reconnect back-off: wait() hands out signals that fire when the
## test advances the clock past them.

var now := 0.0
var _pending: Array = []   # [deadline, Timer-like holder]


class Holder extends RefCounted:
	signal timeout


func wait(seconds: float) -> Signal:
	var h := Holder.new()
	_pending.append([now + seconds, h])
	return h.timeout


## Advance by `seconds`, firing every timer that comes due, in order.
func advance(seconds: float) -> void:
	var end := now + seconds
	while true:
		_pending.sort_custom(func(a, b) -> bool: return a[0] < b[0])
		if _pending.is_empty() or _pending[0][0] > end:
			break
		var p: Array = _pending.pop_front()
		now = p[0]
		p[1].timeout.emit()
	now = end
