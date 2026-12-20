extends PanelContainer

# Shows the relay room code above the chat, so everyone (the host above all, who entered the
# lobby straight from the menu) can read it out to friends who still have to join.

onready var room_code_label : Label = $"MarginContainer/VBoxContainer/RoomCode"


func _ready() -> void:
	var room : String = $"/root/SteamConnection".current_room
	room_code_label.visible = room != ""
	room_code_label.text = "Room: " + room
