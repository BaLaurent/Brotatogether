extends "res://ui/menus/run/difficulty_selection/difficulty_selection.gd"

const SteamConnectionScript = preload("res://mods-unpacked/Pasha-Brotatogether/steam_connection.gd")

const MT_SCENE_READY = SteamConnectionScript.MessageType.MESSAGE_TYPE_SCENE_READY
const MT_DIFFICULTY_STATE = SteamConnectionScript.MessageType.MESSAGE_TYPE_DIFFICULTY_STATE
const MT_DIFFICULTY_CHOSEN = SteamConnectionScript.MessageType.MESSAGE_TYPE_DIFFICULTY_CHOSEN

const SELECTION_SCREEN = "difficulty"

var steam_connection
var brotatogether_options
var is_multiplayer_lobby = false

var inventory_by_string_key : Dictionary
var selection_by_string_key : Dictionary

# Host: difficulty value its cursor is on, resent to a client that arrives after the move.
var _focused_value = null


func _ready():
	steam_connection = $"/root/SteamConnection"
	brotatogether_options = $"/root/BrotogetherOptions"
	is_multiplayer_lobby = brotatogether_options.joining_multiplayer_lobby
	
	if is_multiplayer_lobby:
		brotatogether_options.joining_multiplayer_lobby = false
		brotatogether_options.in_multiplayer_game = true
		
		for difficulty_data in ItemService.difficulties:
			selection_by_string_key[difficulty_data.value] = difficulty_data
		
		for inventory_item in _get_inventories()[0].get_children():
			if inventory_item.item != null:
				inventory_by_string_key[inventory_item.item.value] = inventory_item
		
		steam_connection.connect("net_message", self, "_on_net_message")
		if not steam_connection.is_host():
			steam_connection.send_message(MT_SCENE_READY, {"SCREEN": SELECTION_SCREEN}, 0)


func _on_element_focused(element:InventoryElement, inventory_player_index:int, _displayPanelData: bool = true) -> void:
	# Disregard difficulty updates from clients
	if is_multiplayer_lobby:
		if not steam_connection.is_host():
			return
	
	._on_element_focused(element, inventory_player_index)
	
	if is_multiplayer_lobby and element.item != null and not element.is_special:
		_focused_value = element.item.value
		_send_focus_state()


func _on_element_pressed(element: InventoryElement, _inventory_player_index: int) -> void:
	# Disregard difficulty updates from clients
	if is_multiplayer_lobby:
		if not steam_connection.is_host():
			return
	
	var already_selected = difficulty_selected
	
	._on_element_pressed(element, _inventory_player_index)
	
	# The vanilla press only starts the run on this machine (the scene change is deferred, so
	# the message still leaves first). It also sets up the run from local state: the clients
	# run the same setup from what the host computed.
	if is_multiplayer_lobby and difficulty_selected and not already_selected:
		steam_connection.send_message(MT_DIFFICULTY_CHOSEN, {
			"VALUE": element.item.value,
			"RUN_INIT": _run_init_payload(),
		})


func _run_init_payload() -> Dictionary:
	return {
		"ZONE": RunData.current_zone,
		"BACKGROUND": RunData.current_background.resource_path if RunData.current_background != null else "",
		"ELITES_SPAWN": RunData.elites_spawn,
		"CHECK_ELITE_GENERATION": RunData.check_elite_generation,
		"BOSSES_SPAWN": RunData.bosses_spawn,
		"EVENTS_SPAWN": RunData.events_spawn,
		"EVENTS_FOG_OF_WAR": RunData.events_fog_of_war,
		"EVENTS_BULLET_HELL": RunData.events_bullet_hell,
		"CHECK_NIGHTMARE_EVENT_GENERATION": RunData.check_nightmare_event_generation,
		"ENABLED_DLCS": RunData.enabled_dlcs,
		"ACTIVE_UPDATE_DATA_IDS": RunData.active_update_data_ids,
		"ACTIVE_DLC_STATS": RunData.active_dlc_stats,
		"ACCESSIBILITY": RunData.current_run_accessibility_settings,
		"BAN_MODE": RunData.is_ban_mode_active,
	}


func _send_focus_state() -> void:
	if _focused_value != null:
		steam_connection.send_message(MT_DIFFICULTY_STATE, {"FOCUS_VALUE": _focused_value})


func _on_net_message(message_type : int, data : Dictionary, _sender_index : int) -> void:
	if steam_connection.is_host():
		if message_type == MT_SCENE_READY and str(data.get("SCREEN", "")) == SELECTION_SCREEN:
			_send_focus_state()
	elif message_type == MT_DIFFICULTY_STATE:
		_show_host_focus(int(data.get("FOCUS_VALUE", -1)))
	elif message_type == MT_DIFFICULTY_CHOSEN:
		_start_run_from_host(int(data.get("VALUE", -1)), data.get("RUN_INIT", {}))


# Client: put the host's cursor on its difficulty.
func _show_host_focus(difficulty_value : int) -> void:
	if not inventory_by_string_key.has(difficulty_value):
		return
	_get_focus_emulator(0).bt_set_remote_focus(inventory_by_string_key[difficulty_value])
	var panel = _get_panels()[0]
	panel.visible = true
	_locked_panel1.visible = false
	panel.set_data(selection_by_string_key[difficulty_value], 0)


# Client: the vanilla press (base _on_element_pressed) with the host's run setup in place of
# the parts that roll dice or read the host's settings.
func _start_run_from_host(difficulty_value : int, run_init : Dictionary) -> void:
	if difficulty_selected or not selection_by_string_key.has(difficulty_value):
		return
	difficulty_selected = true
	
	RunData.current_difficulty = difficulty_value
	RunData.current_zone = int(run_init["ZONE"])
	var background_path = str(run_init["BACKGROUND"])
	if background_path != "" and ResourceLoader.exists(background_path):
		RunData.current_background = load(background_path)
	
	RunData.elites_spawn = run_init["ELITES_SPAWN"]
	RunData.check_elite_generation = run_init["CHECK_ELITE_GENERATION"]
	RunData.bosses_spawn = run_init["BOSSES_SPAWN"]
	RunData.events_spawn = run_init["EVENTS_SPAWN"]
	RunData.events_fog_of_war = run_init["EVENTS_FOG_OF_WAR"]
	RunData.events_bullet_hell = run_init["EVENTS_BULLET_HELL"]
	RunData.check_nightmare_event_generation = run_init["CHECK_NIGHTMARE_EVENT_GENERATION"]
	
	RunData.enabled_dlcs = run_init["ENABLED_DLCS"]
	RunData.active_update_data_ids = run_init["ACTIVE_UPDATE_DATA_IDS"]
	RunData.active_dlc_stats = run_init["ACTIVE_DLC_STATS"]
	ItemService.init_unlocked_pool()
	
	for effect in selection_by_string_key[difficulty_value].effects:
		effect.apply(0)
	
	RunData.is_ban_mode_active = bool(run_init["BAN_MODE"])
	for player_index in range(RunData.get_player_count()):
		var player_run_data = RunData.players_data[player_index]
		player_run_data.uses_ban = RunData.is_ban_mode_active
		player_run_data.remaining_ban_token = RunData.BAN_MAX_TOKEN
	
	RunData.current_run_accessibility_settings = run_init["ACCESSIBILITY"]
	ProgressData.load_status = LoadStatus.SAVE_OK
	ProgressData.increment_stat("run_started")
	ProgressData.data["chal_hourglass_quit_wave"] = false
	var _error = get_tree().change_scene(MenuData.game_scene)
