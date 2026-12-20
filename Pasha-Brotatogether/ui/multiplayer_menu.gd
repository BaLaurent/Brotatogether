extends Control

const ChatMessage = preload("res://mods-unpacked/Pasha-Brotatogether/ui/chat/chat_message.tscn")
const RelayClient = preload("res://mods-unpacked/Pasha-Brotatogether/net/relay_client.gd")

# No 0/O or 1/I: codes get read out loud and typed by hand.
const ROOM_CODE_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const ROOM_CODE_LENGTH := 5
const ROOM_CODE_MAX_LENGTH := 12
const NAME_MAX_LENGTH := 24

onready var chat_messages = $"%ChatMessages"
onready var form : VBoxContainer = $"%Form"

# Manual on ready vars
var steam_connection
var brotatogether_options

var server_input : LineEdit
var room_input : LineEdit
var name_input : LineEdit
var host_button : Button
var join_button : Button
var status_label : Label


# Called when the node enters the scene tree for the first time.
func _ready():
	steam_connection = $"/root/SteamConnection"
	steam_connection.connect("join_blocked", self, "_on_join_blocked")

	brotatogether_options = $"/root/BrotogetherOptions"

	for message in steam_connection.pending_system_messages:
		_add_system_message(message)
	steam_connection.pending_system_messages.clear()

	_build_form()
	host_button.grab_focus()
	CoopService.clear_coop_players()


func _build_form() -> void:
	server_input = _add_field("Server", "host:port", 64)
	server_input.text = "%s:%d" % [brotatogether_options.relay_server, brotatogether_options.relay_port]

	room_input = _add_field("Room code", "Leave empty and press Host to get a code", ROOM_CODE_MAX_LENGTH)
	room_input.text = brotatogether_options.room_code
	var _err = room_input.connect("text_changed", self, "_on_room_text_changed")
	_err = room_input.connect("text_entered", self, "_on_room_text_entered")

	name_input = _add_field("Your name", "", NAME_MAX_LENGTH)
	name_input.text = brotatogether_options.player_name

	var buttons := HBoxContainer.new()
	buttons.add_constant_override("separation", 16)
	form.add_child(buttons)

	host_button = Button.new()
	host_button.text = "Host"
	_err = host_button.connect("pressed", self, "_on_host_button_pressed")
	buttons.add_child(host_button)

	join_button = Button.new()
	join_button.text = "Join"
	_err = join_button.connect("pressed", self, "_on_join_button_pressed")
	buttons.add_child(join_button)

	var solo_button := Button.new()
	solo_button.text = "Solo Test"
	_err = solo_button.connect("pressed", self, "_on_solo_test_button_pressed")
	buttons.add_child(solo_button)

	status_label = Label.new()
	status_label.autowrap = true
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(status_label)


func _add_field(label_text : String, placeholder : String, max_length : int) -> LineEdit:
	var column := VBoxContainer.new()
	form.add_child(column)

	var label := Label.new()
	label.text = label_text
	column.add_child(label)

	var input := LineEdit.new()
	input.placeholder_text = placeholder
	input.max_length = max_length
	column.add_child(input)
	return input


func _input(event:InputEvent)->void :
	manage_back(event)


func manage_back(event:InputEvent)->void :
	if event.is_action_pressed("ui_cancel"):
		_leave_menu()


func _on_back_button_pressed():
	_leave_menu()


func _leave_menu() -> void:
	# Cancels a connection attempt still in flight.
	steam_connection.leave_game_lobby()
	RunData.current_zone = 0
	RunData.reload_music = false
	var _error = get_tree().change_scene(MenuData.title_screen_scene)


func _on_room_text_changed(text : String) -> void:
	var upper := text.to_upper()
	if upper != text:
		var caret := room_input.caret_position
		room_input.text = upper
		room_input.caret_position = caret


func _on_room_text_entered(_text : String) -> void:
	_on_join_button_pressed()


func _on_host_button_pressed() -> void:
	if room_input.text.strip_edges() == "":
		room_input.text = _generate_room_code()
	_start_connection("host")


func _on_join_button_pressed() -> void:
	if room_input.text.strip_edges() == "":
		_set_status("Type the room code your host gave you.")
		return
	_start_connection("join")


func _generate_room_code() -> String:
	randomize()
	var code := ""
	for _i in ROOM_CODE_LENGTH:
		code += ROOM_CODE_ALPHABET[randi() % ROOM_CODE_ALPHABET.length()]
	return code


# "host" or "host:port" -> {"server", "port"}; empty when the text is not an address.
func _parse_server(text : String) -> Dictionary:
	var address := text.strip_edges()
	var port : int = RelayClient.DEFAULT_PORT
	var colon := address.rfind(":")
	if colon != -1:
		var port_text := address.substr(colon + 1)
		if not port_text.is_valid_integer():
			return {}
		port = int(port_text)
		address = address.substr(0, colon)
	if address == "" or port < 1 or port > 65535:
		return {}
	return {"server": address, "port": port}


func _start_connection(role : String) -> void:
	var server := _parse_server(server_input.text)
	if server.empty():
		_set_status("The server must look like host:port.")
		return
	var player_name := name_input.text.strip_edges()
	if player_name == "":
		player_name = "Player"
	var room := room_input.text.strip_edges().to_upper()

	brotatogether_options.relay_server = server["server"]
	brotatogether_options.relay_port = server["port"]
	brotatogether_options.room_code = room
	brotatogether_options.player_name = player_name
	brotatogether_options.save_relay_settings()

	_set_busy(true)
	_set_status("Connecting...")
	var err : int
	if role == "host":
		err = steam_connection.host_room(server["server"], server["port"], room, player_name)
	else:
		err = steam_connection.join_room(server["server"], server["port"], room, player_name)
	if err != OK:
		_set_busy(false)
		_set_status("Could not start the connection (error %d). Check the server address." % err)


func _set_busy(busy : bool) -> void:
	host_button.disabled = busy
	join_button.disabled = busy


func _set_status(text : String) -> void:
	status_label.text = text


func _add_system_message(message : String) -> void:
	var new_message_node = ChatMessage.instance()
	new_message_node.message = message
	new_message_node.username = "SYSTEM"
	chat_messages.add_child(new_message_node)


func _on_join_blocked(reason) -> void:
	_set_busy(false)
	_set_status(str(reason))


func _on_solo_test_button_pressed() -> void:
	var player_name := name_input.text.strip_edges()
	steam_connection.begin_solo_test(player_name if player_name != "" else "Player")
	var _error = get_tree().change_scene(MenuData.character_selection_scene)
