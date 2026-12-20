extends "res://ui/menus/run/character_selection.gd"

const ChatPanel = preload("res://mods-unpacked/Pasha-Brotatogether/ui/chat_panel.tscn")
const ChatMessage = preload("res://mods-unpacked/Pasha-Brotatogether/ui/chat/chat_message.tscn")
const UsernameLabel = preload("res://mods-unpacked/Pasha-Brotatogether/ui/username_label.tscn")

const MULTIPLAYER_CLIENT_PLAYER_TYPE = 10
const SELECTION_SCREEN = "character"
const KEY_RANDOM = "RANDOM"
# Time for the deferred first focus of every seat to land, see _replay_selection_state.
const SETTLE_SECONDS = 0.1

var steam_connection
var brotatogether_options
var selection_sync

var is_multiplayer_lobby = false

var lobby_chat_panel
var lobby_chat_messsages
var lobby_chat_input

var panel_parent_container

var panels_array
var visible_panel_index : int = 0

# Mapped inventory elements by character my_id ("RANDOM" for the random element). Used to
# move a remote player's cursor.
var inventory_by_string_key : Dictionary

# Mapped CharacterData by my_id. Kept independent of inventory elements to avoid complications
# around randoms and locked items.
var selections_by_string_key : Dictionary

var username_labels = []

# True while a table received from the host is being replayed on the widgets: the widgets'
# own signals must not be sent back as intents.
var _applying_state = false

# Key each seat's panel currently shows, see _pick_for_seat.
var _seat_shown_key = {}


func _ready():
	steam_connection = $"/root/SteamConnection"
	steam_connection.connect("game_lobby_chat_received", self, "_received_lobby_chat")
	
	# A join still reloads the scene (the simplest way to grow the vanilla panel set); the
	# picks survive in SelectionSync. A leave is handled in place so the remaining players
	# keep their picks.
	steam_connection.connect("lobby_players_updated", self, "reload_scene")
	steam_connection.connect("lobby_roster_changed", self, "_on_lobby_roster_changed")
	steam_connection.connect("lobby_slots_updated", self, "_refresh_slot_controls")
	
	brotatogether_options = $"/root/BrotogetherOptions"
	is_multiplayer_lobby = brotatogether_options.joining_multiplayer_lobby
	
	if is_multiplayer_lobby:
		RunData.is_coop_run = true
		# Vanilla _ready already ran init(), which connects "toggled"; a second init()
		# double-connects it (the CoopButton "already connected" error). Only re-read pressed.
		if _coop_button.is_connected("toggled", _coop_button, "_on_toggled"):
			_coop_button.pressed = RunData.play_mode != RunData.PlayMode.SOLO
		else:
			_coop_button.init()
		_coop_button.hide()
		var run_options_top_panel = _run_options_panel.get_node("MarginContainer/VBoxContainer/HBoxContainer")
		run_options_top_panel.remove_child(run_options_top_panel.get_node("Icon"))
		
		# Add left and right buttons to the heading
		var run_options_left_arrow : TextureButton = TextureButton.new()
		run_options_left_arrow.texture_normal = load("res://ui/menus/global/arrow_left.png")
		run_options_top_panel.add_child(run_options_left_arrow)
		run_options_top_panel.move_child(run_options_left_arrow, 0)
		var _err = run_options_left_arrow.connect("pressed", self, "_on_pressed_left_menu_arrow")
		
		var run_options_right_arrow : TextureButton = TextureButton.new()
		run_options_right_arrow.texture_normal = load("res://ui/menus/global/arrow_right.png")
		run_options_top_panel.add_child(run_options_right_arrow)
		_err =  run_options_right_arrow.connect("pressed", self, "_on_pressed_right_menu_arrow")
		
		panel_parent_container = _run_options_panel.get_parent()
		
		var username_label_player_1 : Label = UsernameLabel.instance()
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel1/vboxContainer".add_child(username_label_player_1)
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel1/vboxContainer".move_child(username_label_player_1, 0)
		username_labels.push_back(username_label_player_1)
		
		var username_label_player_2 : Label = UsernameLabel.instance()
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel2/vboxContainer".add_child(username_label_player_2)
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel2/vboxContainer".move_child(username_label_player_2, 0)
		username_labels.push_back(username_label_player_2)
		
		var username_label_player_3 : Label = UsernameLabel.instance()
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel3/vboxContainer".add_child(username_label_player_3)
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel3/vboxContainer".move_child(username_label_player_3, 0)
		username_labels.push_back(username_label_player_3)
		
		var username_label_player_4 : Label = UsernameLabel.instance()
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel4/vboxContainer".add_child(username_label_player_4)
		$"MarginContainer/VBoxContainer/DescriptionContainer/HBoxContainer/Panel4/vboxContainer".move_child(username_label_player_4, 0)
		username_labels.push_back(username_label_player_4)
		
		for index in steam_connection.lobby_member_names.size():
			username_labels[index].text = steam_connection.lobby_member_names[index]
		_build_slot_controls()
		
		lobby_chat_panel = ChatPanel.instance()
		lobby_chat_panel.get_node("MarginContainer/VBoxContainer/HBoxContainer/ChatTitle").text = "Lobby Chat"
		var lobby_chat_left_arrow = lobby_chat_panel.get_node("MarginContainer/VBoxContainer/HBoxContainer/LeftArrow")
		_err = lobby_chat_left_arrow.connect("pressed", self, "_on_pressed_left_menu_arrow")
		var lobby_chat_right_arrow = lobby_chat_panel.get_node("MarginContainer/VBoxContainer/HBoxContainer/RightArrow")
		_err = lobby_chat_right_arrow.connect("pressed", self, "_on_pressed_right_menu_arrow")
		panel_parent_container.add_child_below_node(_run_options_panel, lobby_chat_panel)
		
		lobby_chat_messsages = lobby_chat_panel.get_node("MarginContainer/VBoxContainer/ScrollContainer/ChatMessages")
		lobby_chat_input = lobby_chat_panel.get_node("MarginContainer/VBoxContainer/ChatInput")
		lobby_chat_input.connect("text_entered", self, "_on_lobby_chat_text_entered")
		
		panels_array = [_run_options_panel, lobby_chat_panel]
		update_panel_visiblility()
		
		for member_index in steam_connection.lobby_members.size():
			var member_id = steam_connection.lobby_members[member_index]
			if member_id == steam_connection.steam_id:
				CoopService._add_player(0, MULTIPLAYER_CLIENT_PLAYER_TYPE)
			else:
				CoopService._add_player(100 + member_index, MULTIPLAYER_CLIENT_PLAYER_TYPE)
			
		for character_data in _get_all_possible_elements(0):
			selections_by_string_key[character_data.my_id] = character_data
		
		for element in _get_inventories()[0].get_children():
			if element.is_random:
				inventory_by_string_key[KEY_RANDOM] = element
			elif element.item != null:
				inventory_by_string_key[element.item.my_id] = element

		for panel in _get_panels():
			panel._small(true)
		
		# The zone is the host's call, it travels with the completed selection.
		_zone_selection_button.disabled = not steam_connection.is_host()
		
		selection_sync = $"/root/SelectionSync"
		selection_sync.connect("state_applied", self, "_on_selection_state_applied")
		selection_sync.connect("selection_completed", self, "_on_selection_completed_net")
		selection_sync.enter_screen(SELECTION_SCREEN, steam_connection.lobby_members.size())
		get_tree().create_timer(SETTLE_SECONDS).connect("timeout", self, "_replay_selection_state")


# The vanilla _ready queues a deferred first focus for every seat (element 0), itself deferring
# the actual focus change once more. A table replayed before those land is overwritten by them.
func _replay_selection_state() -> void:
	if selection_sync.screen == SELECTION_SCREEN:
		_apply_slots(selection_sync.slots)


func _on_pressed_left_menu_arrow() -> void:
	visible_panel_index = (visible_panel_index - 1 + panels_array.size()) % panels_array.size()
	update_panel_visiblility()
 

func _on_pressed_right_menu_arrow() -> void:
	visible_panel_index = (visible_panel_index + 1) % panels_array.size()
	update_panel_visiblility()


func update_panel_visiblility() -> void:
	for index in panels_array.size():
		if index == visible_panel_index:
			panels_array[index].visible = true
		else:
			panels_array[index].visible = false


func _received_lobby_chat(user, message) -> void:
	var new_message_node = ChatMessage.instance()
	new_message_node.message = message
	new_message_node.username = user
	lobby_chat_messsages.add_child(new_message_node)


func _on_lobby_chat_text_entered(message):
	steam_connection.send_lobby_chat_message(message)
	lobby_chat_input.clear()


func _go_back() -> void:
	if is_multiplayer_lobby:
		selection_sync.leave_screen()
	._go_back()


func reload_scene() -> void:
	$"/root/BrotogetherOptions".joining_multiplayer_lobby = true
	var _error = get_tree().change_scene(MenuData.character_selection_scene)


func character_key(character : Resource) -> String:
	if character == null:
		return KEY_RANDOM
	return character.my_id


# The selection key of a focused element, "" for one that cannot be picked (locked, special).
func element_key(element : InventoryElement) -> String:
	if element.is_random:
		return KEY_RANDOM
	if element.is_special or element.item == null:
		return ""
	return element.item.my_id


func _on_element_focused(element:InventoryElement, inventory_player_index:int, _displayPanelData: bool = true) -> void:
	# Elements focused by a direct call (no focus emulator signal in flight) belong to the
	# seat the caller names, as in vanilla's hover path.
	if is_multiplayer_lobby and FocusEmulatorSignal.get_player_index(element) < 0:
		FocusEmulatorSignal.set_expected_control(element, inventory_player_index)
	
	._on_element_focused(element, inventory_player_index)
	
	if not is_multiplayer_lobby or _applying_state or selection_sync == null:
		return
	# Only the local seat's cursor is the local player's pick: every other seat is a remote
	# player's emulator, whose focus changes are replays of the host's table.
	var player_index = FocusEmulatorSignal.get_player_index(element)
	if player_index != steam_connection.get_my_index() or _has_player_selected[player_index]:
		return
	var key = element_key(element)
	if key != "":
		selection_sync.local_intent("focus", key)


func _set_selected_element(player_index:int) -> void:
	if _has_player_selected[player_index]:
		return

	._set_selected_element(player_index)

	if brotatogether_options.is_solo_test:
		var all_selected = true
		for i in RunData.get_player_count():
			if not _has_player_selected[i]:
				all_selected = false
				break
		if all_selected:
			CoopService.listening_for_inputs = false
			_selections_completed_timer.start()

	if is_multiplayer_lobby and not _applying_state and player_index == steam_connection.get_my_index():
		selection_sync.local_intent("confirm", _confirmed_key(player_index))


func _clear_selected_element(player_index:int) -> void:
	var was_selected = _has_player_selected[player_index]
	
	._clear_selected_element(player_index)
	
	if is_multiplayer_lobby and was_selected and not _applying_state and selection_sync != null and player_index == steam_connection.get_my_index():
		selection_sync.local_intent("cancel", "")


# The pick a seat just confirmed. A random press resolves to a random character right away in
# vanilla, but the panel keeps saying RANDOM and the host draws the real one at the end.
func _confirmed_key(player_index : int) -> String:
	var element = _latest_focused_element[player_index]
	if is_instance_valid(element) and element.is_random:
		return KEY_RANDOM
	return character_key(_player_characters[player_index])


func _on_selection_state_applied(screen : String, slots : Array) -> void:
	if screen == SELECTION_SCREEN:
		_apply_slots(slots)


func _apply_slots(slots : Array) -> void:
	_applying_state = true
	var my_index = steam_connection.get_my_index()
	for player_index in int(min(slots.size(), RunData.get_player_count())):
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
	if not confirmed:
		_clear_selected_element(player_index)
		return
	_pick_for_seat(player_index, str(slot["KEY"]), true)


func _apply_remote_slot(player_index : int, slot : Dictionary) -> void:
	var key = str(slot["KEY"])
	var confirmed = bool(slot["CONFIRMED"])
	if _has_player_selected[player_index]:
		if confirmed and _player_characters[player_index] == selections_by_string_key.get(key):
			return
		_clear_selected_element(player_index)
	_pick_for_seat(player_index, key, confirmed)


# Show a seat's cursor and panel on `key`, and mark it selected when `confirmed`.
func _pick_for_seat(player_index : int, key : String, confirmed : bool) -> void:
	var is_local_seat = player_index == steam_connection.get_my_index()
	var element = inventory_by_string_key.get(key)
	if element != null:
		var emulator = _get_focus_emulator(player_index)
		if is_local_seat:
			emulator.focused_control = element
		else:
			emulator.bt_set_remote_focus(element)
	
	# A remote seat's panel is only redrawn when its key changed: every broadcast replays all seats.
	if is_local_seat or _seat_shown_key.get(player_index) != key:
		_seat_shown_key[player_index] = key
		var panel = _get_panels()[player_index]
		panel.visible = true
		if element != null and not element.is_random:
			_display_element_panel_data(element, player_index)
		else:
			panel._show_random()
	
	if confirmed:
		_player_characters[player_index] = selections_by_string_key.get(key)
		._set_selected_element(player_index)


func _random_available_character() -> CharacterData:
	var available_elements : = []
	for displayed_element in displayed_elements[0]:
		if not displayed_element.is_locked and _get_item_disabled_update(displayed_element) == null and _get_item_disabled_dlc_stat(displayed_element) == "":
			available_elements.push_back(displayed_element)
	return Utils.get_rand_element(available_elements)


func _on_selections_completed() -> void:
	if not is_multiplayer_lobby:
		._on_selections_completed()
		return
	# Only the host decides, once: the completion timer can fire again after the table was
	# already handed out.
	if not steam_connection.is_host() or selection_sync.screen != SELECTION_SCREEN:
		return
	
	if ProgressData.settings.zone_is_random:
		var available_zone_ids = []
		for i in range(_random_zone_index):
			available_zone_ids.append(_zone_selection_button.get_item_id(i))
		_setup_zone(available_zone_ids[randi() % available_zone_ids.size()])
	
	var slots = selection_sync.slots
	var characters = []
	for player_index in RunData.get_player_count():
		var key = str(slots[player_index]["KEY"]) if player_index < slots.size() else KEY_RANDOM
		var character = selections_by_string_key.get(key)
		if character == null:
			character = _random_available_character()
		_player_characters[player_index] = character
		RunData.add_character(character, player_index)
		characters.push_back(character.my_id)
	
	selection_sync.complete({
		"SCREEN": SELECTION_SCREEN,
		"CHARACTERS": characters,
		"ZONE": RunData.current_zone,
		"SOME_PLAYER_HAS_WEAPON_SLOTS": RunData.some_player_has_weapon_slots(),
	})


# Every peer, the host included (it already added the characters while deciding).
func _on_selection_completed_net(screen : String, payload : Dictionary) -> void:
	if screen != SELECTION_SCREEN:
		return
	
	if not steam_connection.is_host():
		if int(payload["ZONE"]) != RunData.current_zone:
			_setup_zone(int(payload["ZONE"]))
		var characters = payload["CHARACTERS"]
		for player_index in int(min(characters.size(), RunData.get_player_count())):
			var character = selections_by_string_key.get(str(characters[player_index]))
			if character == null:
				push_error("[Brotatogether] host picked unknown character %s" % str(characters[player_index]))
				return
			_player_characters[player_index] = character
			RunData.add_character(character, player_index)
	
	if payload["SOME_PLAYER_HAS_WEAPON_SLOTS"]:
		_change_scene(MenuData.weapon_selection_scene)
	else:
		RunData.add_starting_items_and_weapons()
		_change_scene(MenuData.difficulty_selection_scene)


# --- Lobby slot controls ------------------------------------------------------------------
# Per slot (index = player index): Kick under an occupied name (host), a "Waiting for a
# player..." box on the vanilla CoopJoinPanel of an empty slot (+ Lock for the host), and the
# vanilla LockedPanel re-labelled "Slot locked" for a closed slot (+ Unlock for the host). Lock
# state lives in SteamConnection.locked_slots (host publishes it with the roster).
var _slot_kick_buttons := []
var _slot_lock_buttons := []
var _slot_unlock_buttons := []
var _slot_wait_boxes := []      # our CenterContainer inside each CoopJoinPanel
var _slot_controls_built := false
const EMPTY_SLOT_WIDTH := 160   # px; player panel 370 + run options 320 + gaps must fit 1920


func _build_slot_controls() -> void:
	if not is_multiplayer_lobby or _slot_controls_built:
		return
	_slot_controls_built = true
	var host = steam_connection.is_host()
	var join_panels = _get_coop_join_panels()
	var locked_panels = _get_locked_panels()
	for i in username_labels.size():
		var kick : Button = null
		if host:
			kick = Button.new()
			kick.text = "Kick"
			kick.connect("pressed", self, "_on_kick_pressed", [i])
			var holder = username_labels[i].get_parent()
			holder.add_child(kick)
			holder.move_child(kick, username_labels[i].get_index() + 1)
		if i == 0 and brotatogether_options.room_code != "":
			var room_label := Label.new()
			room_label.text = "Room code: %s" % brotatogether_options.room_code
			room_label.align = Label.ALIGN_CENTER
			var holder0 = username_labels[0].get_parent()
			holder0.add_child(room_label)
			holder0.move_child(room_label, username_labels[0].get_index() + 1)
		_slot_kick_buttons.push_back(kick)

		var wait_box : CenterContainer = null
		var lock : Button = null
		if i < join_panels.size() and join_panels[i] != null:
			var jp = join_panels[i]
			# Vanilla parks all four CoopJoinPanels at the END of the row, so an open slot always
			# rendered at the far right whichever slot was unlocked. Seat it right after its own
			# LockedPanel so open / locked / occupied all draw in the slot's position.
			if i < locked_panels.size() and locked_panels[i] != null and jp.get_parent() == locked_panels[i].get_parent():
				jp.get_parent().move_child(jp, locked_panels[i].get_index() + 1)
			# Vanilla sizes these for the local-coop join instructions (370 px); three of them next
			# to a player panel and the run-options panel overflow 1920 px, so keep empty slots narrow.
			jp.rect_min_size = Vector2(EMPTY_SLOT_WIDTH, 0)
			wait_box = CenterContainer.new()
			wait_box.size_flags_horizontal = SIZE_EXPAND_FILL
			wait_box.size_flags_vertical = SIZE_EXPAND_FILL
			var box = VBoxContainer.new()
			box.alignment = BoxContainer.ALIGN_CENTER
			var wait_label = Label.new()
			wait_label.text = "Open slot"
			wait_label.align = Label.ALIGN_CENTER
			box.add_child(wait_label)
			if host and i > 0:
				lock = Button.new()
				lock.text = "Lock"
				lock.connect("pressed", self, "_on_lock_pressed", [i, true])
				box.add_child(lock)
			wait_box.add_child(box)
			jp.add_child(wait_box)
		_slot_wait_boxes.push_back(wait_box)
		_slot_lock_buttons.push_back(lock)

		var unlock : Button = null
		if i < locked_panels.size() and locked_panels[i] != null:
			var lp = locked_panels[i]
			lp.rect_min_size = Vector2(EMPTY_SLOT_WIDTH, 0)
			var desc = lp.get_node_or_null("MarginContainer/VBoxContainer/Description")
			if desc != null:
				desc.text = "Locked"
			if host and i > 0:
				unlock = Button.new()
				unlock.text = "Unlock"
				unlock.connect("pressed", self, "_on_lock_pressed", [i, false])
				var vbox = lp.get_node_or_null("MarginContainer/VBoxContainer")
				if vbox != null:
					vbox.add_child(unlock)
		_slot_unlock_buttons.push_back(unlock)
	_refresh_slot_controls()


func _refresh_slot_controls() -> void:
	if not is_multiplayer_lobby or not _slot_controls_built:
		return
	var occupied = steam_connection.lobby_members.size()
	var join_panels = _get_coop_join_panels()
	var locked_panels = _get_locked_panels()
	for i in username_labels.size():
		username_labels[i].text = steam_connection.lobby_member_names[i] if i < steam_connection.lobby_member_names.size() else ""
		var is_occupied = i < occupied
		var is_locked = (not is_occupied) and i < steam_connection.locked_slots.size() and steam_connection.locked_slots[i]
		if _slot_kick_buttons[i] != null:
			_slot_kick_buttons[i].visible = is_occupied and i > 0
		if i < join_panels.size() and join_panels[i] != null:
			var jp = join_panels[i]
			jp.visible = not is_occupied and not is_locked
			# Only our waiting box shows; vanilla's "press to join" content is for local co-op.
			for child in jp.get_children():
				child.visible = child == _slot_wait_boxes[i]
		if i < locked_panels.size() and locked_panels[i] != null:
			locked_panels[i].visible = is_locked
		if _slot_lock_buttons[i] != null:
			_slot_lock_buttons[i].visible = not is_occupied and not is_locked
		if _slot_unlock_buttons[i] != null:
			_slot_unlock_buttons[i].visible = is_locked


func _on_lock_pressed(slot : int, locked : bool) -> void:
	steam_connection.set_slot_locked(slot, locked)


# Vanilla re-shows join panels / hides locked panels whenever the player count changes;
# re-apply the lobby's slot state on top.
func _update_character_selection_player_count_ui() -> void:
	._update_character_selection_player_count_ui()
	_refresh_slot_controls()


func _on_kick_pressed(slot : int) -> void:
	steam_connection.kick_player(slot)


# A member left during character selection: drop its seat in place. Seats above it shift down,
# so every seat is reset and replayed from the table (SelectionSync already compacted it).
func _on_lobby_roster_changed(removed_indices : Array) -> void:
	if not is_multiplayer_lobby:
		return
	var idxs = removed_indices.duplicate()
	idxs.sort()
	idxs.invert()
	for idx in idxs:
		if idx <= 0 or idx >= RunData.get_player_count():
			continue
		# Raw device from connected_players: get_remapped_player_device is overridden by the
		# AutoBattler to hand bot slots a debug device, which is not what _remove_player keys on.
		var device = CoopService.connected_players[idx][0] if idx < CoopService.connected_players.size() else -1
		if device != -1:
			CoopService._remove_player(device)   # vanilla shrinks RunData + the panels via connected_players_updated
	_seat_shown_key.clear()
	_applying_state = true
	for player_index in _has_player_selected.size():
		_clear_selected_element(player_index)
	_applying_state = false
	_refresh_slot_controls()
	_apply_slots(selection_sync.slots)
