extends "res://ui/menus/run/coop_end_run.gd"

# In a network run the room stays open on this screen and the host decides what comes next:
# Restart replays the run and New run goes back to the lobby, for everyone
# (steam_connection.gd host_restart_run / host_back_to_lobby). Clients follow: their Restart and
# New run are greyed out, and Exit leaves the room. Out of a room this is the vanilla screen.

var steam_connection


func _ready() -> void:
	steam_connection = $"/root/SteamConnection"
	if _bt_in_room() and not steam_connection.is_host():
		_restart_button.disabled = true
		_new_run_button.disabled = true


func _bt_in_room() -> bool:
	return $"/root/BrotogetherOptions".in_multiplayer_game and steam_connection.game_lobby_id > 0


func _on_RestartButton_pressed() -> void:
	if not _bt_in_room():
		._on_RestartButton_pressed()
		return
	if _button_pressed or not steam_connection.is_host():
		return
	_button_pressed = true
	steam_connection.host_restart_run()


func _on_NewRunButton_pressed() -> void:
	if not _bt_in_room():
		._on_NewRunButton_pressed()
		return
	if _button_pressed or not steam_connection.is_host():
		return
	_button_pressed = true
	steam_connection.host_back_to_lobby()
