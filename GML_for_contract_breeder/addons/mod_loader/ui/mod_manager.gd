extends CanvasLayer

const PAUSE_WHILE_OPEN := true
const FALLBACK_THEME := preload("res://addons/mod_loader/ui/mod_manager_theme.tres")

@onready var open_button: Button = %OpenButton
@onready var overlay: ColorRect = %Overlay
@onready var mod_list: ItemList = %ModList
@onready var mod_title: Label = %ModTitle
@onready var mod_meta: Label = %ModMeta
@onready var mod_details: RichTextLabel = %ModDetails
@onready var enable_button: Button = %EnableButton
@onready var notice: Label = %Notice

var selected_id := ""
var initial_states: Dictionary = {}
var previous_pause := false
var is_open := false
var session_entered := false


func _ready() -> void:
	# Show the panel in the scene editor for layout editing.
	overlay.hide()
	_apply_theme()
	var game := get_node_or_null("/root/Game")
	if game != null:
		session_entered = bool(game.get("started"))
	var events := get_node_or_null("/root/Events")
	if events != null and events.has_signal("state_loaded"):
		events.connect("state_loaded", _on_game_started)
	get_tree().scene_changed.connect(_on_scene_changed)
	open_button.visible = not session_entered
	process_mode = Node.PROCESS_MODE_ALWAYS
	open_button.pressed.connect(_open)
	%CloseButton.pressed.connect(_close)
	mod_list.item_selected.connect(_select_mod)
	enable_button.toggled.connect(_set_enabled)
	for id in ModLoaderStore.mod_data:
		var data: ModData = ModLoaderStore.mod_data[id]
		initial_states[id] = data.is_active
	_refresh_list()


func _input(event: InputEvent) -> void:
	if session_entered:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F8:
			if is_open:
				_close()
			else:
				_open()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and is_open:
			_close()
			get_viewport().set_input_as_handled()


func _open() -> void:
	if is_open or session_entered:
		return
	is_open = true
	previous_pause = get_tree().paused
	if PAUSE_WHILE_OPEN:
		get_tree().paused = true
	open_button.hide()
	overlay.show()
	_refresh_list()
	%CloseButton.grab_focus()


func _close() -> void:
	if not is_open:
		return
	is_open = false
	overlay.hide()
	open_button.visible = not session_entered
	if PAUSE_WHILE_OPEN:
		get_tree().paused = previous_pause


func _exit_tree() -> void:
	if is_open and PAUSE_WHILE_OPEN and get_tree() != null:
		get_tree().paused = previous_pause


func _requested_state(id: String) -> bool:
	var profile: ModUserProfile = ModLoaderStore.current_user_profile
	if profile != null and profile.mod_list.has(id):
		return bool(profile.mod_list[id].get("is_active", false))
	var data: ModData = ModLoaderStore.mod_data.get(id)
	return data != null and data.is_active


func _refresh_list() -> void:
	mod_list.clear()
	var ids: Array = ModLoaderStore.mod_data.keys()
	ids.sort()
	var selected_index := -1
	for id_value in ids:
		var id := String(id_value)
		var data: ModData = ModLoaderStore.mod_data[id]
		var state := "Enabled" if _requested_state(id) else "Disabled"
		if not data.is_loadable:
			state = "Failed"
		elif _requested_state(id) != bool(initial_states.get(id, false)):
			state = "Restart pending"
		var index := mod_list.add_item("%s   ·   %s" % [id, state])
		mod_list.set_item_metadata(index, id)
		if id == selected_id:
			selected_index = index
	if selected_index < 0 and mod_list.item_count > 0:
		selected_index = 0
	if selected_index >= 0:
		mod_list.select(selected_index)
		_select_mod(selected_index)
	else:
		selected_id = ""
		mod_title.text = "No mods found"
		mod_meta.text = ""
		mod_details.text = "Install a mod ZIP in the game's mods folder, then restart."
		enable_button.disabled = true
		enable_button.set_pressed_no_signal(false)
	_update_notice()


func _select_mod(index: int) -> void:
	selected_id = String(mod_list.get_item_metadata(index))
	var data: ModData = ModLoaderStore.mod_data[selected_id]
	var manifest: ModManifest = data.manifest
	mod_title.text = selected_id
	mod_meta.text = "Version %s  ·  %s" % [
		manifest.version_number if manifest != null else "Unknown",
		"ZIP" if not data.zip_path.is_empty() else "Unpacked"
	]
	var sections := PackedStringArray()
	if manifest != null:
		sections.append(manifest.description if not manifest.description.is_empty() else "No description provided.")
		if not manifest.authors.is_empty():
			sections.append("Authors: " + ", ".join(manifest.authors))
		if not manifest.dependencies.is_empty():
			sections.append("Dependencies: " + ", ".join(manifest.dependencies))
		for message in manifest.validation_messages_error:
			sections.append("Error: " + message)
		for message in manifest.validation_messages_warning:
			sections.append("Warning: " + message)
	for message in data.load_errors:
		sections.append("Error: " + message)
	for message in data.load_warnings:
		sections.append("Warning: " + message)
	for entry in ModLoaderLog.get_all():
		if entry.mod_name != selected_id and not entry.mod_name.begins_with(selected_id + ":"):
			continue
		if entry.type in ["error", "fatal", "warning"]:
			sections.append("%s: %s" % [entry.type.capitalize(), entry.message])
	if data.is_locked:
		sections.append("This mod is locked by the loader.")
	mod_details.text = "\n\n".join(sections)
	enable_button.set_pressed_no_signal(_requested_state(selected_id))
	enable_button.text = "Disable on next launch" if _requested_state(selected_id) else "Enable on next launch"
	enable_button.disabled = data.is_locked or (not data.is_loadable and not _requested_state(selected_id))


func _set_enabled(enabled: bool) -> void:
	if selected_id.is_empty() or ModLoaderStore.current_user_profile == null:
		return
	var success := ModLoaderUserProfile.enable_mod(selected_id) if enabled else ModLoaderUserProfile.disable_mod(selected_id)
	if not success:
		notice.text = "Could not change this mod. Check its warnings or lock status."
		_select_mod(mod_list.get_selected_items()[0])
		return
	_refresh_list()


func _update_notice() -> void:
	var changed := false
	for id in initial_states:
		if _requested_state(String(id)) != bool(initial_states[id]):
			changed = true
			break
	notice.text = "Restart the game to apply changes." if changed else "Changes apply after restarting the game."


# Reuse the game's project theme where available and style the controls
# that the game theme does not define.
func _apply_theme() -> void:
	var project_theme: Theme = ThemeDB.get_project_theme()
	var manager_theme: Theme = FALLBACK_THEME
	if project_theme != null:
		manager_theme = project_theme.duplicate() as Theme
		for type_name in ["ItemList", "VScrollBar", "HScrollBar"]:
			for style_name in FALLBACK_THEME.get_stylebox_list(type_name):
				manager_theme.set_stylebox(style_name, type_name, FALLBACK_THEME.get_stylebox(style_name, type_name))
			for color_name in FALLBACK_THEME.get_color_list(type_name):
				manager_theme.set_color(color_name, type_name, FALLBACK_THEME.get_color(color_name, type_name))
	open_button.theme = manager_theme
	overlay.theme = manager_theme


func _on_game_started() -> void:
	session_entered = true
	if is_open:
		_close()
	open_button.hide()


func _on_scene_changed() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	if scene.scene_file_path in ["res://scenes/menu/main_menu.tscn", "res://scenes/menu/age_gate.tscn"]:
		session_entered = false
		open_button.show()
