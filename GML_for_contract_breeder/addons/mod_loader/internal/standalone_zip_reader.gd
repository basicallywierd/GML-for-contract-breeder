extends RefCounted

# Read ordinary single-disk ZIP archives without Godot's optional ZIP module.
# Exposes GML's reader interface with paths rooted at mods-unpacked/.
const MAX_ARCHIVE := 536870912
const MAX_ENTRY := 134217728
const MAX_TOTAL := 536870912
const MAX_FILES := 10000
var _data := PackedByteArray()
var _entries: Dictionary = {}

func _u16(pos: int) -> int:
	return _data.decode_u16(pos)

func _u32(pos: int) -> int:
	return _data.decode_u32(pos)

func open(path: String) -> Error:
	_entries.clear()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	var size := file.get_length()
	if size < 22 or size > MAX_ARCHIVE:
		return ERR_FILE_CORRUPT
	_data = file.get_buffer(size)
	var end := -1
	for p in range(size - 22, maxi(-1, size - 65558), -1):
		if _u32(p) == 0x06054b50 and p + 22 + _u16(p + 20) == size:
			end = p
			break
	if end < 0 or _u16(end + 4) != 0 or _u16(end + 6) != 0:
		return ERR_FILE_CORRUPT
	var count := _u16(end + 10)
	var central_size := _u32(end + 12)
	var pos := _u32(end + 16)
	if count != _u16(end + 8) or count > MAX_FILES or pos + central_size > end:
		return ERR_FILE_CORRUPT
	var central_end := pos + central_size
	var raw: Dictionary = {}
	var total := 0
	for _i in range(count):
		if pos + 46 > central_end or _u32(pos) != 0x02014b50:
			return ERR_FILE_CORRUPT
		var flags := _u16(pos + 8)
		var method := _u16(pos + 10)
		var crc := _u32(pos + 16)
		var packed := _u32(pos + 20)
		var unpacked := _u32(pos + 24)
		var name_len := _u16(pos + 28)
		var extra_len := _u16(pos + 30)
		var comment_len := _u16(pos + 32)
		var local := _u32(pos + 42)
		if pos + 46 + name_len + extra_len + comment_len > central_end:
			return ERR_FILE_CORRUPT
		var name := _data.slice(pos + 46, pos + 46 + name_len).get_string_from_utf8()
		pos += 46 + name_len + extra_len + comment_len
		if name.ends_with("/"):
			continue
		if (flags & 1) != 0 or method not in [0, 8]:
			return ERR_UNAVAILABLE
		if name.is_empty() or name.contains("\\") or name.begins_with("/") or name.contains(":"):
			return ERR_INVALID_DATA
		for part in name.split("/"):
			if part.is_empty() or part == "." or part == "..":
				return ERR_INVALID_DATA
		total += unpacked
		if unpacked > MAX_ENTRY or total > MAX_TOTAL or local + 30 > size:
			return ERR_OUT_OF_MEMORY
		if _u32(local) != 0x04034b50:
			return ERR_FILE_CORRUPT
		var start := local + 30 + _u16(local + 26) + _u16(local + 28)
		if start + packed > size or raw.has(name):
			return ERR_FILE_CORRUPT
		raw[name] = [start, packed, unpacked, method, crc]
	# Accept mods-unpacked/ID/files and ID/files. Require one mod per archive.
	var root := ""
	for name: String in raw:
		if name == "manifest.json" or name == "mod_main.gd":
			return ERR_INVALID_DATA
		var parts := name.split("/")
		var candidate := parts[0]
		if candidate == "mods-unpacked":
			if parts.size() < 3:
				return ERR_INVALID_DATA
			candidate += "/" + parts[1]
		if root.is_empty():
			root = candidate
		elif root != candidate:
			return ERR_INVALID_DATA
	if root.is_empty() or not raw.has(root + "/manifest.json") or not raw.has(root + "/mod_main.gd"):
		return ERR_INVALID_DATA
	var id := root.get_file()
	if id.is_empty() or id.contains("."):
		return ERR_INVALID_DATA
	for name: String in raw:
		_entries["mods-unpacked/" + id + name.trim_prefix(root)] = raw[name]
	return OK

func get_files() -> PackedStringArray:
	return PackedStringArray(_entries.keys())

func file_exists(path: String) -> bool:
	return _entries.has(path.trim_prefix("res://"))

func entry_size(path: String) -> int:
	var key := path.trim_prefix("res://")
	return int(_entries[key][2]) if _entries.has(key) else -1

func read_file(path: String) -> PackedByteArray:
	var key := path.trim_prefix("res://")
	if not _entries.has(key):
		return PackedByteArray()
	var e: Array = _entries[key]
	var bytes := _data.slice(e[0], e[0] + e[1])
	if e[3] == 0:
		return bytes if bytes.size() == e[2] else PackedByteArray()
	# ZIP stores raw deflate. Wrap it in gzip using the CRC and size from
	# the central directory so Godot's built-in decompressor can read it.
	var gzip := PackedByteArray([31, 139, 8, 0, 0, 0, 0, 0, 0, 3])
	gzip.append_array(bytes)
	var trailer := PackedByteArray()
	trailer.resize(8)
	trailer.encode_u32(0, e[4])
	trailer.encode_u32(4, e[2])
	gzip.append_array(trailer)
	if e[2] == 0:
		return PackedByteArray()
	var result := gzip.decompress(e[2], FileAccess.COMPRESSION_GZIP)
	if result.size() != e[2]:
		push_error("GML standalone: invalid compressed entry: " + key)
		return PackedByteArray()
	return result
