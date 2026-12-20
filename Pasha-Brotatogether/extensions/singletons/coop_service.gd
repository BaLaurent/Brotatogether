extends "res://singletons/coop_service.gd"


# Brotatogether lobbies seat players themselves (bt_add_network_players). A key held on the
# selection screen would otherwise add a phantom local player next to them.
func _can_add_new_device() -> bool:
	var options = get_node_or_null("/root/BrotogetherOptions")
	if options != null and (options.joining_multiplayer_lobby or options.in_multiplayer_game):
		return false
	return ._can_add_new_device()


func is_player_using_gamepad(player_index) -> bool:
	if get_remapped_player_device(player_index) >= 50:
		return false
	
	return .is_player_using_gamepad(player_index)


# Brotatogether registers every lobby member with player type 10 (MULTIPLAYER_CLIENT_PLAYER_TYPE),
# which is not a PlayerType value. The vanilla lookup below matches on PlayerType, so every co-op
# key hint (lock [E], ban [R], item details [Space], ...) got a null texture and drew an empty gap.
# Multiplayer players play with keyboard and mouse on their own machine, so show the keyboard
# keys. Triggers still resolve to null for keyboard, exactly as they did for type 10, so the
# carousel arrows are unchanged.
const MULTIPLAYER_CLIENT_PLAYER_TYPE = 10


# One co-op player per lobby member, in roster order: this machine's player on device 0, the
# others on placeholder devices (100 + slot) that no local input reaches.
func bt_add_network_players(members : Array, my_id : int) -> void:
	for member_index in members.size():
		_add_player(0 if members[member_index] == my_id else 100 + member_index, MULTIPLAYER_CLIENT_PLAYER_TYPE)

func get_player_key_texture(action: String, player_index: int) -> Texture:
	if player_index >= 0 and player_index < len(connected_players) and get_player_input_type(player_index) == MULTIPLAYER_CLIENT_PLAYER_TYPE:
		return get_input_type_key_texture(action, PlayerType.KEYBOARD_AND_MOUSE, 0)
	return .get_player_key_texture(action, player_index)
