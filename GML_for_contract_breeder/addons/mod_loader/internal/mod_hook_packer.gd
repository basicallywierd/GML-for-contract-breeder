class_name _ModLoaderModHookPacker
extends RefCounted

static func start() -> void:
	push_error("GML standalone: script hook pack generation requires ZIP support and is disabled.")