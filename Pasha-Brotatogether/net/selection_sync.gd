extends Node

# Host-authoritative sync of the character and weapon selection screens (/root/SelectionSync).
#
# The host owns one slot per player index (focused key, confirmed flag, last acknowledged
# client sequence, weapon picks) and rebroadcasts the whole table after every change. The table
# lives in this node, not in the screens: a roster change reloads the screen, and the table has
# to survive that. Clients never move their own cursor from a broadcast; their own slot is only
# taken back from the host when the host has acknowledged their latest intent.

signal state_applied(screen, slots)
signal selection_completed(screen, payload)

const SteamConnectionScript = preload("res://mods-unpacked/Pasha-Brotatogether/steam_connection.gd")

const MT_INTENT = SteamConnectionScript.MessageType.MESSAGE_TYPE_SELECTION_INTENT
const MT_STATE = SteamConnectionScript.MessageType.MESSAGE_TYPE_SELECTION_STATE
const MT_COMPLETE = SteamConnectionScript.MessageType.MESSAGE_TYPE_SELECTION_COMPLETE
const MT_SCENE_READY = SteamConnectionScript.MessageType.MESSAGE_TYPE_SCENE_READY

const KEY_RANDOM := "RANDOM"
const HOST_INDEX := 0
const TICK_SECONDS := 1.0

# Active screen ("" = none), the slot table, and the revision of that table. On the host `rev`
# is the revision it last published, on a client the last revision it applied.
var screen := ""
var slots := []
var rev := 0

# Client: sequence of the latest intent sent this screen and a copy of it, resent until the
# host acknowledges it (the host may not have reached the screen yet when it was first sent).
var my_seq := 0
var _last_intent := {}

var steam_connection
var _tick_timer: Timer


func _ready() -> void:
	steam_connection = $"/root/SteamConnection"
	var _e = steam_connection.connect("net_message", self, "_on_net_message")
	_e = steam_connection.connect("lobby_roster_changed", self, "_on_lobby_roster_changed")

	_tick_timer = Timer.new()
	_tick_timer.wait_time = TICK_SECONDS
	_tick_timer.one_shot = false
	_tick_timer.autostart = true
	add_child(_tick_timer)
	_e = _tick_timer.connect("timeout", self, "_on_tick")


# Called by a screen's _ready, after it connected state_applied / selection_completed. The
# host keeps the table when the same screen is re-entered (a reload after a roster change) and
# only grows or truncates it to the new player count; it applies the table to the fresh screen
# through state_applied. A client asks the host to resend the table.
func enter_screen(screen_name: String, player_count: int) -> void:
	if screen != screen_name:
		screen = screen_name
		slots = []
		rev = 0
		my_seq = 0
		_last_intent = {}

	if steam_connection.is_host():
		while slots.size() < player_count:
			slots.push_back(_new_slot())
		while slots.size() > player_count:
			slots.pop_back()
		rev += 1
		_log_state()
		_broadcast()
		emit_signal("state_applied", screen, slots)
	else:
		rev = 0
		steam_connection.send_message(MT_SCENE_READY, {"SCREEN": screen}, HOST_INDEX)


# The local player's action. The host applies it to its own slot at once; a client sends it to
# the host and keeps applying it locally through the screen's own widgets.
func local_intent(kind: String, key: String, picks: Array = []) -> void:
	if screen == "":
		return
	my_seq += 1
	var intent := {
		"SCREEN": screen,
		"SEQ": my_seq,
		"KIND": kind,
		"KEY": key,
		"PICKS": picks,
	}
	if steam_connection.is_host():
		_apply_intent(steam_connection.get_my_index(), intent)
	else:
		_last_intent = intent
		steam_connection.send_message(MT_INTENT, intent, HOST_INDEX)


# Host only: confirm another player's slot on its behalf (a member that left mid-run must not
# stall the stage).
func host_confirm_slot(index: int) -> void:
	if screen == "" or not steam_connection.is_host() or index < 0 or index >= slots.size():
		return
	var slot: Dictionary = slots[index]
	if slot["CONFIRMED"]:
		return
	slot["KEY"] = KEY_RANDOM
	slot["PICKS"] = []
	slot["CONFIRMED"] = true
	_publish()


# Host only: the screen is done. Everyone, the host included, applies the payload through
# selection_completed and the table is dropped.
func complete(payload: Dictionary) -> void:
	if screen == "" or not steam_connection.is_host():
		return
	var done_screen := screen
	payload["SCREEN"] = done_screen
	steam_connection.send_message(MT_COMPLETE, payload)
	print("BTSEL complete screen=%s" % done_screen)
	leave_screen()
	emit_signal("selection_completed", done_screen, payload)


func leave_screen() -> void:
	screen = ""
	slots = []
	rev = 0
	my_seq = 0
	_last_intent = {}


func _new_slot() -> Dictionary:
	return {"KEY": KEY_RANDOM, "CONFIRMED": false, "ACK_SEQ": 0, "PICKS": []}


func _on_net_message(message_type: int, data: Dictionary, sender_index: int) -> void:
	if message_type == MT_INTENT:
		if steam_connection.is_host():
			_apply_intent(sender_index, data)
	elif message_type == MT_STATE:
		if not steam_connection.is_host():
			_apply_state(data)
	elif message_type == MT_COMPLETE:
		if not steam_connection.is_host():
			_apply_complete(data)
	elif message_type == MT_SCENE_READY:
		if steam_connection.is_host() and str(data.get("SCREEN", "")) == screen:
			_broadcast()


# A member left while the lobby was still open, its slot is compacted away. The host compacts
# the table and republishes it. A client's cached table is indexed by the old roster: it drops
# it and takes the next one (the host's republish, or its next once-a-second rebroadcast).
func _on_lobby_roster_changed(removed_indices: Array) -> void:
	if screen == "":
		return
	if not steam_connection.is_host():
		slots = []
		rev = 0
		return
	var ordered := removed_indices.duplicate()
	ordered.sort()
	ordered.invert()
	for index in ordered:
		if index > HOST_INDEX and index < slots.size():
			slots.remove(index)
	_publish()


func _on_tick() -> void:
	if screen == "":
		return
	var current = get_tree().current_scene
	# The flow was left (back to the menu, kicked, run started): a stale table must not leak
	# into the next lobby's screen of the same name.
	if current != null and not ("_has_player_selected" in current):
		leave_screen()
		return
	if steam_connection.is_host():
		_broadcast()


func _apply_intent(index: int, intent: Dictionary) -> void:
	if index < 0 or index >= slots.size() or str(intent.get("SCREEN", "")) != screen:
		return
	var seq := int(intent.get("SEQ", 0))
	var slot: Dictionary = slots[index]
	if seq <= int(slot["ACK_SEQ"]):
		return
	slot["ACK_SEQ"] = seq

	var key := str(intent.get("KEY", ""))
	var picks = intent.get("PICKS", [])
	var kind := str(intent.get("KIND", ""))
	if kind == "focus":
		if not slot["CONFIRMED"]:
			slot["KEY"] = key
	elif kind == "confirm":
		slot["KEY"] = key
		slot["CONFIRMED"] = true
		slot["PICKS"] = picks if typeof(picks) == TYPE_ARRAY else []
	elif kind == "cancel":
		slot["CONFIRMED"] = false
		slot["PICKS"] = []
	_publish()


func _apply_state(data: Dictionary) -> void:
	if str(data.get("SCREEN", "")) != screen:
		return
	var incoming = data.get("SLOTS", [])
	if typeof(incoming) != TYPE_ARRAY:
		return
	_resend_unacknowledged_intent(incoming)

	var new_rev := int(data.get("REV", 0))
	if new_rev <= rev:
		return
	rev = new_rev
	slots = []
	for entry in incoming:
		slots.push_back(_sanitized_slot(entry))
	_log_state()
	emit_signal("state_applied", screen, slots)


func _apply_complete(data: Dictionary) -> void:
	var done_screen := str(data.get("SCREEN", ""))
	if done_screen != screen:
		return
	print("BTSEL complete screen=%s" % done_screen)
	leave_screen()
	emit_signal("selection_completed", done_screen, data)


func _resend_unacknowledged_intent(incoming: Array) -> void:
	if _last_intent.empty():
		return
	var my_index: int = steam_connection.get_my_index()
	if my_index < 0 or my_index >= incoming.size() or typeof(incoming[my_index]) != TYPE_DICTIONARY:
		return
	if int(incoming[my_index].get("ACK_SEQ", 0)) < my_seq:
		steam_connection.send_message(MT_INTENT, _last_intent, HOST_INDEX)


func _sanitized_slot(entry) -> Dictionary:
	var slot := _new_slot()
	if typeof(entry) != TYPE_DICTIONARY:
		return slot
	slot["KEY"] = str(entry.get("KEY", KEY_RANDOM))
	slot["CONFIRMED"] = bool(entry.get("CONFIRMED", false))
	slot["ACK_SEQ"] = int(entry.get("ACK_SEQ", 0))
	var picks = entry.get("PICKS", [])
	slot["PICKS"] = picks if typeof(picks) == TYPE_ARRAY else []
	return slot


# Host: the table changed.
func _publish() -> void:
	rev += 1
	_log_state()
	_broadcast()
	emit_signal("state_applied", screen, slots)


func _broadcast() -> void:
	if steam_connection.lobby_members.size() <= 1:
		return
	steam_connection.send_message(MT_STATE, {"SCREEN": screen, "REV": rev, "SLOTS": slots})


func _log_state() -> void:
	var parts := []
	for index in slots.size():
		parts.push_back("%d:%s:%d" % [index, slots[index]["KEY"], 1 if slots[index]["CONFIRMED"] else 0])
	print("BTSEL screen=%s rev=%d slots=%s" % [screen, rev, ",".join(parts)])
