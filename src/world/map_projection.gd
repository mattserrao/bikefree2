class_name MapProjection
extends RefCounted
## A map's frame: x metres east and z metres south of its origin, y up (equirectangular, as
## tools/build_map.py builds it).

var lat0 := 0.0
var lon0 := 0.0
var kx := 111320.0
var ky := 110540.0


static func from_world(world: Dictionary) -> MapProjection:
	var p := MapProjection.new()
	p.lat0 = world.origin.lat
	p.lon0 = world.origin.lon
	p.kx = world.kx
	p.ky = world.ky
	return p


func xz(lat: float, lon: float) -> Vector2:
	return Vector2((lon - lon0) * kx, -(lat - lat0) * ky)


func to_world(lat: float, lon: float, ele: float) -> Vector3:
	var v := xz(lat, lon)
	return Vector3(v.x, ele, v.y)


func lat_lon(x: float, z: float) -> Vector2:
	return Vector2(lat0 - z / ky, lon0 + x / kx)
