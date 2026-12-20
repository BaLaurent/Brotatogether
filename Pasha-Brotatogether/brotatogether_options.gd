extends Node

# TODO rename options to globals

var joining_multiplayer_lobby : bool = false
var is_solo_test : bool = false

var in_multiplayer_game : bool = false

var current_network_id : int = 0
# Set by the gpe_spawner extension when it seeds the map roll; Main's _ready re-randomizes.
var map_rng_seeded : bool = false

var batched_enemy_deaths = {}
var batched_unit_flashes = {}
var batched_floating_text = []
var batched_hit_particles = []
var batched_explosions = []
var batched_hit_effects = []
var batched_sounds = []
var batched_2d_sounds = []
var batched_holes = []   # 1.2 brachiosaurus stomp holes, [x, y] each (gpe_spawner extension)

# Relay connection settings, persisted in user://brotatogether_relay.cfg (section "relay").
const RELAY_CFG_PATH := "user://brotatogether_relay.cfg"
const RELAY_CFG_SECTION := "relay"

var relay_server : String = "93.127.163.226"
var relay_port : int = 27700
var room_code : String = ""
var player_name : String = ""


func _ready() -> void:
	var cfg := ConfigFile.new()
	var loaded := cfg.load(RELAY_CFG_PATH) == OK
	if loaded:
		relay_server = str(cfg.get_value(RELAY_CFG_SECTION, "server", relay_server))
		relay_port = int(cfg.get_value(RELAY_CFG_SECTION, "port", relay_port))
		room_code = str(cfg.get_value(RELAY_CFG_SECTION, "room", room_code))
		player_name = str(cfg.get_value(RELAY_CFG_SECTION, "name", player_name))
	if player_name.strip_edges() == "":
		player_name = _default_player_name()


func save_relay_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value(RELAY_CFG_SECTION, "server", relay_server)
	cfg.set_value(RELAY_CFG_SECTION, "port", relay_port)
	cfg.set_value(RELAY_CFG_SECTION, "room", room_code)
	cfg.set_value(RELAY_CFG_SECTION, "name", player_name)
	var err := cfg.save(RELAY_CFG_PATH)
	if err != OK:
		print("WARNING - could not save relay settings: error ", err)


func _default_player_name() -> String:
	var persona := str(Steam.getPersonaName()) if Engine.has_singleton("Steam") and Steam.loggedOn() else ""
	return persona if persona.strip_edges() != "" else "Player"
