extends "res://singletons/run_data.gd"

var steam_connection
var brotatogether_options

var is_multiplayer_lobby = false


func init_multiplayer() -> void:
	steam_connection = $"/root/SteamConnection"
	brotatogether_options = $"/root/BrotogetherOptions"
	
	steam_connection.leave_game_lobby()


# Vanilla clears is_coop_run and the player count in RunData.reset(), but nothing cleared
# brotatogether_options.in_multiplayer_game, so after a network run every extension in this mod
# kept taking its multiplayer path in the next solo run. Every way out of a network run that does
# not keep the room (Exit on the end-run screen, the in-game restart menu) goes through reset(),
# which leaves the room. The end-run screen's Restart and New run keep it
# (steam_connection.gd _reset_run_data_in_room).
func reset(restart: bool = false) -> void :
	if brotatogether_options != null and brotatogether_options.in_multiplayer_game:
		brotatogether_options.in_multiplayer_game = false
		if steam_connection != null:
			steam_connection.leave_game_lobby()
	.reset(restart)


func lock_player_shop_item(item_data: ItemParentData, wave_value: int, player_index: int)->void :
	if brotatogether_options.in_multiplayer_game:
		if steam_connection.is_host():
			.lock_player_shop_item(item_data, wave_value, player_index)
		steam_connection.shop_lock_item(item_data.my_id, wave_value)
	else:
		.lock_player_shop_item(item_data, wave_value, player_index)


func unlock_player_shop_item(item_data: ItemParentData, player_index: int)->void :
	if brotatogether_options.in_multiplayer_game:
		if steam_connection.is_host():
			.unlock_player_shop_item(item_data, player_index)
		steam_connection.shop_unlock_item(item_data.my_id)
	else:
		.unlock_player_shop_item(item_data, player_index)
