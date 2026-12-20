extends "res://ui/menus/run/weapon_selection.gd"

const SELECTION_SCREEN = "weapon"
const KEY_RANDOM = "RANDOM"
# Time for the deferred first focus of every seat to land, see _replay_selection_state.
const SETTLE_SECONDS = 0.1

var steam_connection
var brotatogether_options
var selection_sync
var is_multiplayer_lobby = false

var selections_by_string_key : Dictionary

# True while a table received from the host is being replayed on the widgets: the widgets'
# own signals must not be sent back as intents.
var _applying_state = false

# Key each seat's panel currently shows, see _show_seat_key.
var _seat_shown_key = {}

# Per seat: inventory element by weapon / item my_id ("RANDOM" for the random element).
var inventory_maps : Array


func _ready():
	steam_connection = $"/root/SteamConnection"
	steam_connection.connect("player_left_run", self, "_on_player_left_run")
	
	brotatogether_options = $"/root/BrotogetherOptions"
	is_multiplayer_lobby = brotatogether_options.joining_multiplayer_lobby
	
	if is_multiplayer_lobby:
		for weapon_data in ItemService.weapons:
			selections_by_string_key[weapon_item_to_string(weapon_data)] = weapon_data
		# 1.2: a character's starting ITEMS are offered on this screen too.
		for item_data in ItemService.items:
			selections_by_string_key[weapon_item_to_string(item_data)] = item_data
	
	inventory_maps = []
	var inventories = _get_inventories()
	for player_index in int(min(RunData.get_player_count(), inventories.size())):
		var inventory_map = {}
		for inventory_item in inventories[player_index].get_children():
			inventory_map[weapon_item_to_string(inventory_item.item)] = inventory_item
		inventory_maps.push_back(inventory_map)
	
	if is_multiplayer_lobby:
		selection_sync = $"/root/SelectionSync"
		selection_sync.connect("state_applied", self, "_on_selection_state_applied")
		selection_sync.connect("selection_completed", self, "_on_selection_completed_net")
		selection_sync.enter_screen(SELECTION_SCREEN, RunData.get_player_count())
		get_tree().create_timer(SETTLE_SECONDS).connect("timeout", self, "_replay_selection_state")


# The vanilla _ready queues a deferred first focus for every seat, itself deferring the actual
# focus change once more. A table replayed before those land is overwritten by them.
func _replay_selection_state() -> void:
	if selection_sync.screen == SELECTION_SCREEN:
		_apply_slots(selection_sync.slots)


func weapon_item_to_string(item : Resource) -> String:
	if item == null:
		return KEY_RANDOM
	return item.my_id


# A seat that has nothing to pick (no weapon slot, no starting item choice) is marked selected
# by the vanilla _ready on every peer; the table never hears about it.
func _is_auto_seat(player_index : int) -> bool:
	return not RunData.player_has_weapon_slots(player_index) and not RunData.player_has_starting_items(player_index)


func _on_element_focused(element:InventoryElement, inventory_player_index:int, _displayPanelData: bool = true) -> void:
	# Elements focused by a direct call (no focus emulator signal in flight) belong to the
	# seat the caller names, as in vanilla's hover path.
	if is_multiplayer_lobby and FocusEmulatorSignal.get_player_index(element) < 0:
		FocusEmulatorSignal.set_expected_control(element, inventory_player_index)
	
	._on_element_focused(element, inventory_player_index)
	
	if not is_multiplayer_lobby or _applying_state or selection_sync == null:
		return
	# Every seat but the local one is a remote player's emulator replaying the host's table.
	var player_index = FocusEmulatorSignal.get_player_index(element)
	if player_index != steam_connection.get_my_index() or _has_player_selected[player_index] or _is_auto_seat(player_index):
		return
	selection_sync.local_intent("focus", weapon_item_to_string(element.item))


func _set_selected_element(p_player_index:int) -> void:
	if _has_player_selected[p_player_index]:
		return

	# This happens during the base _ready for characters with no weapon slots.
	if not steam_connection:
		_has_player_selected[p_player_index] = true
		return

	._set_selected_element(p_player_index)

	if brotatogether_options.is_solo_test:
		var all_selected = true
		for i in RunData.get_player_count():
			if not _has_player_selected[i]:
				all_selected = false
				break
		if all_selected:
			CoopService.listening_for_inputs = false
			_selections_completed_timer.start()

	if is_multiplayer_lobby and not _applying_state and p_player_index == steam_connection.get_my_index() and not _is_auto_seat(p_player_index):
		var picks = _pick_ids(p_player_index)
		selection_sync.local_intent("confirm", picks.back() if not picks.empty() else KEY_RANDOM, picks)


func _clear_selected_element(player_index:int) -> void:
	var was_selected = _has_player_selected[player_index]
	
	._clear_selected_element(player_index)
	
	if is_multiplayer_lobby and was_selected and not _applying_state and selection_sync != null and player_index == steam_connection.get_my_index() and not _is_auto_seat(player_index):
		selection_sync.local_intent("cancel", "")


func _pick_ids(player_index : int) -> Array:
	var ids = []
	if player_index < _player_weapons.size():
		for pick in _player_weapons[player_index]:
			if pick != null:
				ids.push_back(weapon_item_to_string(pick))
	return ids


func _on_selection_state_applied(screen : String, slots : Array) -> void:
	if screen == SELECTION_SCREEN:
		_apply_slots(slots)


func _apply_slots(slots : Array) -> void:
	_applying_state = true
	var my_index = steam_connection.get_my_index()
	for player_index in int(min(slots.size(), inventory_maps.size())):
		if _is_auto_seat(player_index):
			continue
		if player_index == my_index:
			_apply_own_slot(player_index, slots[player_index])
		else:
			_apply_remote_slot(player_index, slots[player_index])
	_applying_state = false


# The local seat belongs to the local widgets. The host's view of it is only taken over once
# the host has seen the latest local action (its ACK_SEQ caught up), which is what restores a
# pick the reload of this screen wiped.
func _apply_own_slot(player_index : int, slot : Dictionary) -> void:
	if int(slot["ACK_SEQ"]) < selection_sync.my_seq:
		return
	var confirmed = bool(slot["CONFIRMED"])
	if confirmed == _has_player_selected[player_index]:
		return
	if confirmed:
		_confirm_seat(player_index, slot)
	else:
		_clear_selected_element(player_index)


func _apply_remote_slot(player_index : int, slot : Dictionary) -> void:
	var confirmed = bool(slot["CONFIRMED"])
	var picks = slot["PICKS"]
	if _has_player_selected[player_index]:
		if confirmed and _pick_ids(player_index) == picks:
			return
		_clear_selected_element(player_index)
		_player_weapons[player_index] = []
	if confirmed:
		_confirm_seat(player_index, slot)
	else:
		_show_seat_key(player_index, str(slot["KEY"]))


func _confirm_seat(player_index : int, slot : Dictionary) -> void:
	var resolved = []
	for pick_id in slot["PICKS"]:
		if selections_by_string_key.has(pick_id):
			resolved.push_back(selections_by_string_key[pick_id])
	_player_weapons[player_index] = resolved
	_show_seat_key(player_index, str(slot["KEY"]))
	._set_selected_element(player_index)


# Move a seat's cursor to the element `key` and show it on the seat's panel.
func _show_seat_key(player_index : int, key : String) -> void:
	var is_local_seat = player_index == steam_connection.get_my_index()
	var element = inventory_maps[player_index].get(key)
	if element == null:
		return
	var emulator = _get_focus_emulator(player_index)
	if is_local_seat:
		emulator.focused_control = element
	else:
		emulator.bt_set_remote_focus(element)
	
	# A remote seat's panel is only redrawn when its key changed: every broadcast replays all seats.
	if is_local_seat or _seat_shown_key.get(player_index) != key:
		_seat_shown_key[player_index] = key
		_get_panels()[player_index].visible = true
		_display_element_panel_data(element, player_index)


func _on_selections_completed() -> void:
	if not is_multiplayer_lobby:
		._on_selections_completed()
		return
	# Only the host decides, once: the completion timer can fire again after the picks were
	# already handed out.
	if not steam_connection.is_host() or selection_sync.screen != SELECTION_SCREEN:
		return
	
	var items_before = []
	for player_index in RunData.get_player_count():
		items_before.push_back(RunData.players_data[player_index].items.size())
		var picks = _player_weapons[player_index] if player_index < _player_weapons.size() else []
		
		# A slot that never confirmed (left, or a character with nothing to pick) falls back
		# to a random pickable element, like vanilla's random button.
		if picks.empty() and RunData.player_has_weapon_slots(player_index):
			var available_elements: = []
			for element in displayed_elements[player_index]:
				if not element.is_locked and _get_item_disabled_update(element) == null:
					available_elements.push_back(element)
			var fallback = Utils.get_rand_element(available_elements)
			if fallback != null:
				picks = [fallback]
		
		for pick in picks:
			if pick is WeaponData:
				var _weapon = RunData.add_weapon(pick, player_index, true)
			elif pick is ItemData:
				RunData.add_item(pick, player_index, true)
	
	RunData.add_starting_items_and_weapons()
	
	var all_selected_weapons = []
	var all_selected_items = []
	for player_index in RunData.get_player_count():
		var selected_weapons = []
		for owned_weapon in RunData.players_data[player_index].weapons:
			selected_weapons.push_back(weapon_item_to_string(owned_weapon))
		all_selected_weapons.push_back(selected_weapons)
		# Only what this screen added (picked items + the character's starting items): the
		# client already holds everything from before it, like the character itself.
		var selected_items = []
		var owned_items = RunData.players_data[player_index].items
		for item_index in range(items_before[player_index], owned_items.size()):
			selected_items.push_back(weapon_item_to_string(owned_items[item_index]))
		all_selected_items.push_back(selected_items)
	
	selection_sync.complete({
		"SCREEN": SELECTION_SCREEN,
		"WEAPONS": all_selected_weapons,
		"ITEMS": all_selected_items,
	})


# Every peer, the host included (it already applied the picks while deciding).
func _on_selection_completed_net(screen : String, payload : Dictionary) -> void:
	if screen != SELECTION_SCREEN:
		return
	
	if not steam_connection.is_host():
		var selected_weapons = payload["WEAPONS"]
		var selected_items = payload["ITEMS"]
		for player_index in int(min(selected_weapons.size(), RunData.get_player_count())):
			RunData.players_data[player_index].weapons.clear()
			for weapon_id in selected_weapons[player_index]:
				# selections_by_string_key holds the ItemService.weapons resources themselves, so
				# pushing them straight in made every player's starting weapon the SAME object as
				# the item database's (and as the other players', for an identical pick). Anything
				# that writes tracked_value / dmg_dealt_last_wave / is_cursed then edited the
				# database for the rest of the session, and RunData.remove_weapon --- which matches
				# by ItemService.is_same_weapon, i.e. by stats --- could not tell two of them apart.
				# Every other path into players_data.weapons goes through RunData.add_weapon, which
				# duplicates; match that.
				var selected_weapon = selections_by_string_key.get(weapon_id)
				if selected_weapon == null:
					print("WARNING - weapon selection named an unknown weapon ", weapon_id, "; skipping")
					continue
				RunData.players_data[player_index].weapons.push_back(selected_weapon.duplicate())
			# Starting items (1.2 pickable ones and the character's own): through add_item, so the
			# client's local sim (its own movement speed, pickup range) has their effects in wave 1.
			if player_index < selected_items.size():
				for item_id in selected_items[player_index]:
					var selected_item = selections_by_string_key.get(item_id)
					if selected_item is ItemData:
						RunData.add_item(selected_item.duplicate(), player_index)
	
	_change_scene(MenuData.difficulty_selection_scene)


# A member left during weapon selection: confirm its slot so the stage cannot stall on it.
func _on_player_left_run(player_index : int) -> void:
	if is_multiplayer_lobby and steam_connection.is_host() and player_index < RunData.get_player_count():
		selection_sync.host_confirm_slot(player_index)
