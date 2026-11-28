extends SceneTree
## After tools/install_addons.sh: every pinned plugin loads in this Godot version.
##
##   godot --headless --path . --script res://tests/smoke_plugins.gd

func _init() -> void:
	var missing := PackedStringArray()
	for c in ["BluetoothManager", "BleDevice", "Terrain3D", "Terrain3DData"]:
		if not ClassDB.class_exists(c):
			missing.append(c)
	for path in ["res://addons/sky_3d/src/Sky3D.gd", "res://addons/road-generator/nodes/road_manager.gd"]:
		if not ResourceLoader.exists(path) or load(path) == null:
			missing.append(path)
	if missing.is_empty():
		print("plugins ok: GDBLE, Terrain3D, Sky3D, Road Generator")
		quit(0)
	else:
		printerr("missing: ", ", ".join(missing))
		quit(1)
