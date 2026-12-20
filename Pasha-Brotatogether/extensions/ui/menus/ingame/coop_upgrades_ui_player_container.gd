extends "res://ui/menus/ingame/coop_upgrades_ui_player_container.gd"

var steam_connection
var brotatogether_options
var in_multiplayer_game = false

# Client: the host's chooser step for this player, from the last snapshot (main.gd _update_menu).
# Every press sends it, so the host can drop a press made on a screen it has already left.
var bt_step := 0


func _ready():
	steam_connection = $"/root/SteamConnection"
	brotatogether_options = $"/root/BrotogetherOptions"
	in_multiplayer_game = brotatogether_options.in_multiplayer_game


func _bt_client() -> bool:
	return in_multiplayer_game and not steam_connection.is_host()


func _on_RerollButton_pressed() -> void:
	if _bt_client():
		steam_connection.send_chooser_action("reroll", {"STEP": bt_step})
	else:
		._on_RerollButton_pressed()


func _on_choose_button_pressed(upgrade: UpgradeData) -> void:
	if _bt_client():
		steam_connection.send_chooser_action("choose", {"UPGRADE_ID": upgrade.my_id, "STEP": bt_step})
	else:
		._on_choose_button_pressed(upgrade)


func _on_TakeButton_pressed():
	if _bt_client():
		steam_connection.send_chooser_action("take", {"STEP": bt_step})
	else:
		._on_TakeButton_pressed()


func _on_DiscardButton_pressed():
	if _bt_client():
		steam_connection.send_chooser_action("discard", {"STEP": bt_step})
	else:
		._on_DiscardButton_pressed()
