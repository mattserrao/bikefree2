class_name PowerBar
extends Control
## The rider's power against FTP: a bar to 150 % FTP in the training zone's colour, the zone bands
## faint behind it, and a tick at the target (ERG or the workout step) when there is one.

## Zone tops as a fraction of FTP (Coggan): 1 recovery … 6 anaerobic and above.
const ZONES := [0.55, 0.75, 0.9, 1.05, 1.2, 1.5]
const COLOURS := [Color(0.62, 0.64, 0.66), Color(0.25, 0.55, 0.95), Color(0.3, 0.78, 0.4), Color(0.98, 0.82, 0.2),
	Color(0.98, 0.55, 0.15), Color(0.92, 0.25, 0.2)]
const TOP := 1.5

var watts := 0.0
var ftp := 200.0
var target := -1.0          ## watts, or < 0 for none


## The zone (0–5) for a power at this FTP.
static func zone(p_watts: float, p_ftp: float) -> int:
	var f := p_watts / maxf(1.0, p_ftp)
	for i in ZONES.size():
		if f < ZONES[i]:
			return i
	return ZONES.size() - 1


func set_power(p_watts: float, p_ftp: float, p_target := -1.0) -> void:
	if p_watts == watts and p_ftp == ftp and p_target == target:
		return
	watts = p_watts
	ftp = p_ftp
	target = p_target
	queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, Color(0, 0, 0, 0.45))
	var lo := 0.0
	for i in ZONES.size():
		var hi: float = ZONES[i] / TOP
		draw_rect(Rect2(r.size.x * lo, 0, r.size.x * (hi - lo), r.size.y), Color(COLOURS[i], 0.16))
		lo = hi
	var f := clampf(watts / maxf(1.0, ftp) / TOP, 0.0, 1.0)
	draw_rect(Rect2(0, 2, r.size.x * f, r.size.y - 4), COLOURS[zone(watts, ftp)])
	draw_line(Vector2(r.size.x / TOP, 0), Vector2(r.size.x / TOP, r.size.y), Color(1, 1, 1, 0.5), 1.0)   # FTP
	if target >= 0.0:
		var x := r.size.x * clampf(target / maxf(1.0, ftp) / TOP, 0.0, 1.0)
		draw_line(Vector2(x, -3), Vector2(x, r.size.y + 3), Color.WHITE, 3.0)
