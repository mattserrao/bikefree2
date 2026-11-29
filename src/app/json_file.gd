class_name JsonFile
extends RefCounted
## Read and write JSON files safely: a write goes to a temporary file that is renamed over the old
## one, so a crash or a full disk mid-write never leaves half a file.


## The parsed file, or `fallback` if it is missing or not valid JSON.
static func read(path: String, fallback = null):
	if not FileAccess.file_exists(path):
		return fallback
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		return fallback
	var data = JSON.parse_string(text)
	return fallback if data == null else data


## Write `data` as JSON. Returns OK or the error.
static func write(path: String, data) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data))
	var err := f.get_error()
	f.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return err
	return DirAccess.rename_absolute(tmp, path)


static func remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
