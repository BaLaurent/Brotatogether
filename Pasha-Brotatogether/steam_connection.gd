extends Node

const RelayClient = preload("res://mods-unpacked/Pasha-Brotatogether/net/relay_client.gd")

enum MessageType {
	# Report the status of all players to clients. host -> client
	MESSAGE_TYPE_PLAYER_STATUS,

	# A player's shop cursor (a focus dictionary, coop_shop.gd _bt_focus_dict_for_control).
	# Every peer -> every other peer.
	MESSAGE_TYPE_SHOP_INVENTORY_ITEM_FOCUS,

	MESSAGE_TYPE_SHOP_GO_BUTTON_UPDATED,

	MESSAGE_TYPE_SHOP_WEAPON_DISCARD,

	# Unused since 2.3.0 (a client closes its own item popup when it acts); kept so the later ids keep their values.
	MESSAGE_TYPE_SHOP_CLOSE_POPUP,

	MESSAGE_TYPE_SHOP_BUY_ITEM,

	MESSAGE_TYPE_SHOP_REROLL,

	MESSAGE_TYPE_SHOP_LOCK_ITEM,

	MESSAGE_TYPE_SHOP_UNLOCK_ITEM,

	MESSAGE_TYPE_SHOP_COMBINE_WEAPON,

	MESSAGE_TYPE_SHOP_LOBBY_UPDATE,

	MESSAGE_TYPE_LEAVE_SHOP,

	MESSAGE_TYPE_HOST_ROUND_START,

	MESSAGE_TYPE_MAIN_STATE,

	MESSAGE_TYPE_CLIENT_POSITION,

	MESSAGE_TYPE_CLIENT_FOCUS_MAIN_SCENE,

	MESSAGE_TYPE_MAIN_SCENE_REROLL_BUTTON_PRESSED,

	MESSAGE_TYPE_MAIN_SCENE_CHOOSE_UPGRADE_PRESSED,

	MESSAGE_TYPE_MAIN_SCENE_TAKE_BUTTON_PRESSED,

	MESSAGE_TYPE_MAIN_SCENE_DISCARD_BUTTON_PRESSED,

	MESSAGE_TYPE_HOST_ENTERED_SHOP,

	# Reliable event/delta channel split out of MAIN_STATE: enemy deaths, spawn births,
	# hit effects/particles/flashes, floating text, sounds and explosions -- one-shot
	# deltas that must arrive. Lets the high-rate positional MAIN_STATE snapshot go
	# UNRELIABLE (newest-wins) without head-of-line blocking. host -> client
	MESSAGE_TYPE_MAIN_STATE_EVENTS,

	# Client -> host (reliable): re-request enemy spawn statics for ids the client keeps
	# receiving positional rows for but cannot instance (the BTMISS backstop; see
	# extensions/main.gd _missing_statics / _on_enemy_statics_requested).
	MESSAGE_TYPE_ENEMY_STATICS_REQUEST,

	# Host -> clients (reliable): the run is over (every player died, or the last wave
	# was cleared). Sent from Main.clean_up_room the moment the host decides; clients mirror
	# the end-run screen and stay in the room.
	MESSAGE_TYPE_RUN_ENDED,
	# Host -> one client: leave this lobby (kick / refused join). {REASON}
	MESSAGE_TYPE_KICKED,
	# Client -> host (reliable), 1.2 shop actions: dismantle a shop item {ITEM, MECA};
	# meca-upgrade an owned weapon {WEAPON_INDEX, UPGRADED (WeaponData.serialize())}.
	MESSAGE_TYPE_SHOP_DISMANTLE_ITEM,
	MESSAGE_TYPE_SHOP_MECA_UPGRADE,
	# Client -> host (reliable), 1.2 wave-end crate chooser: an owned weapon was combined,
	# recycled or meca-upgraded there. {ACTION, WEAPON_INDEX, UPGRADED (meca only)}
	MESSAGE_TYPE_MAIN_SCENE_WEAPON_ACTION,
	# Host -> clients (UNRELIABLE), 1.6.6: enemy rows split out of a dense MAIN_STATE in
	# chunks small enough for one datagram. {SEQ, ENEMIES, BATCHED_ENEMY_SPAWNS}
	MESSAGE_TYPE_ENEMY_ROWS,
	# Host -> clients (UNRELIABLE), 1.6.12: SIDE_SECTIONS (main.gd) split out of a dense or
	# oversized MAIN_STATE, packed to stay under the unreliable cap. {SEQ, T, ITEMS, ...}
	MESSAGE_TYPE_SIDE_STATE,

	# --- Relay-era types. Appended at the end: the order is part of the wire contract. ---
	# Host -> clients: the seat list. {SLOTS: [member ids], NAMES: [names], LEFT: [indices],
	# LOCKED: [bool x MAX_SLOTS]}
	MESSAGE_TYPE_ROSTER,
	# Any -> all others: lobby chat line. {NAME, TEXT}
	MESSAGE_TYPE_LOBBY_CHAT,
	# Client -> host (unreliable, 1 Hz): {CURRENT_SCENE, RTT_MS}
	MESSAGE_TYPE_STATUS,
	# Generic selection / difficulty / shop-resync types: not interpreted here, dispatch only
	# emits net_message(type, data, sender_index). See net/selection_sync.gd.
	MESSAGE_TYPE_SELECTION_INTENT,
	MESSAGE_TYPE_SELECTION_STATE,
	MESSAGE_TYPE_SELECTION_COMPLETE,
	MESSAGE_TYPE_SCENE_READY,
	MESSAGE_TYPE_DIFFICULTY_STATE,
	MESSAGE_TYPE_DIFFICULTY_CHOSEN,
	MESSAGE_TYPE_SHOP_RESYNC_REQUEST,
	# Host -> one rejoining client (reliable), mid-run reconnect: everything the client needs to
	# rebuild its run. {SCENE: "main"|"shop" ("" = cannot resume, REASON says why), WAVE, ZONE,
	# PLAYERS: [JSON string of PlayerRunData.serialize() per player], CHARACTERS: [ids],
	# BONUS_GOLD, + the scene's own extras (main: ROUND_STARTED, TIME_LEFT, WAVE_OVER, DEAD)}
	MESSAGE_TYPE_RESYNC,
	# Host -> clients, unreliable (CH_STATE): one-shot cosmetic effects split out of
	# MAIN_STATE_EVENTS (main.gd FX_KEYS). A lost packet only loses a flash, a number or a sound.
	MESSAGE_TYPE_FX_EVENTS,
	# Host -> clients (reliable), end-run screen "Restart": the fresh run in the RESYNC format
	# {WAVE, RUN_STATE, BAN_MODE}; each client rebuilds it (_resume_run_from) and loads the main scene.
	MESSAGE_TYPE_RUN_RESTART,
	# Host -> clients (reliable), end-run screen "New run": back to this room's character selection.
	# The ROSTER sent just before it reopens the room. {}
	MESSAGE_TYPE_BACK_TO_LOBBY,
}

# Client: set by _receive_run_ended. Cleared on join, restart and back-to-lobby. A relay link lost
# while it is set is not a mid-run drop, so there is nothing to rejoin.
var run_ended_by_host : bool = false

# Upstream names kept on purpose (27 files use them): since the relay port they hold relay
# values. steam_id = my relay member id; game_lobby_id = 1 while in a relay room, -1 otherwise;
# game_lobby_owner_id = the host's relay member id.
var steam_id : int
var game_lobby_id : int = -1
var game_lobby_owner_id : int = -1
var lobby_members : Array = []
var lobby_member_names : Array = []

# --- Relay connection -------------------------------------------------------------------
# Joining a room: the relay answers HELLO with WELCOME (or REJECT); a joiner then waits for
# the host's ROSTER before entering the lobby scene. CONNECT_TIMEOUT_S bounds both waits.
const CONNECT_TIMEOUT_S := 10.0
const STATUS_INTERVAL_S := 1.0
# Raw payloads below this size are sent as-is; gzip only pays for itself above it.
const GZIP_MIN_BYTES := 256
const FLAG_GZIP := 1

var relay = RelayClient.new()
var current_room : String = ""
# The relay's reject code (no_such_room, room_full, ...) or "incompatible" for the last failed
# join, "" while none failed. Read by bt_harness to retry a join the host has not opened yet.
var last_reject_reason : String = ""
# Remembered across a connection loss so a rejoin reattaches the same member id (relay token).
var _last_server : String = ""
var _last_port : int = RelayClient.DEFAULT_PORT
var _last_room : String = ""
var _last_name : String = ""
var _last_token : String = ""
var _connect_timer : Timer
var _status_timer : Timer
var _awaiting_roster : bool = false   # client: welcomed, not yet seated by a host ROSTER
var _lobby_open : bool = true         # host: false once character selection completed

# --- Lobby roster (host-authoritative) --------------------------------------------------
# Slot order = player index; slot 0 is always the host. The host publishes the roster as a
# ROSTER message (member ids, names, left, locked) and every client rebuilds lobby_members /
# lobby_member_names from it, so all machines agree on indexes. During character selection
# a leaver's slot is compacted away; once the run is set up (lobby closed) indexes must stay
# stable, so the slot stays and the index is listed in "left" instead.
const MAX_SLOTS := 4
var locked_slots : Array = [false, false, false, false]   # host: closed slots (index 0 never)
var left_players : Dictionary = {}    # player_index -> true for members who left mid-run
var _kicked_ids : Dictionary = {}     # host: member ids ejected from this lobby (re-ejected on rejoin)
var _roster_seated : bool = false     # client: a HOST-published roster has included us at least once
var _kick_resent_ms : Dictionary = {}  # host: member id -> last time KICKED was re-sent to a refused id

# Messages to be displayed in the multiplayer menu next time it is entered
var pending_system_messages : Array = []

# Host: player index -> latest round-trip time (client->relay->host plus host->relay), ms.
var player_latencies : Dictionary = {}

# Unreliable datagrams above this size are fragmented by ENet, and losing any fragment
# loses the packet: log (rate-limited) when a CH_STATE message outgrows it.
const UNRELIABLE_MAX_BYTES : int = 1150
const OVERSIZE_LOG_EVERY : int = 600
var last_packet_bytes : int = 0          # wire size of the last payload built (diagnostics)
var oversize_unreliable : int = 0        # CH_STATE payloads that exceeded UNRELIABLE_MAX_BYTES

# Traffic per message type over a window, printed as one BTNET rate line every NET_RATE_WINDOW_MS
# while in a room: which messages fill the link when players report lag or drops.
const NET_RATE_WINDOW_MS : int = 10000
var _net_tx := {}   # message type -> [messages, bytes]
var _net_rx := {}
var _net_rate_start_ms : int = 0

# --- BTLAT: client-side MAIN_STATE latency profiling (--bt-latprof) -----------------------
# Quantifies the two receive-side latencies:
#   L1 steady-state: per-snapshot decode (gunzip+bytes2var) and apply (_state_update) cost.
#   L2 backlog:      when a frame drains >1 queued snapshot (after a client stall), the
#                    recovery frame pays decode+apply for every queued packet even though
#                    only the newest matters -- logged per event with the wasted applies.
# One "pass" = every packet the relay delivered in one physics frame. Inter-arrival gap is
# client-clock; "jitter" subtracts the host's send spacing (SENT_AT_MS delta), which is
# clock-offset-free because both terms are deltas on their own clocks.
# Zero overhead unless --bt-latprof is on the command line. Output: BTLAT lines on stdout.
var _latprof_enabled : bool = false
var _lat_decode_samples := []            # us per MAIN_STATE packet, current window
var _lat_apply_samples := []             # us per MAIN_STATE packet (incl. seq-skipped ~0s)
var _lat_gap_samples := []               # ms between passes that carried MAIN_STATE
var _lat_jitter_samples := []            # ms: arrival gap minus host send gap
var _lat_bytes_samples := []             # wire bytes per MAIN_STATE packet, current window
var _lat_applied : int = 0               # packets fully applied this window
var _lat_packets : int = 0               # MAIN_STATE packets seen this window
var _lat_max_drain : int = 0             # most MAIN_STATE packets in one pass
var _lat_backlog_events : int = 0        # passes with >1 MAIN_STATE packet
var _lat_wasted_applies : int = 0        # superseded-but-applied packets (backlog n-1 each)
var _lat_prev_arrival_ms : int = -1      # client clock, last pass that carried MAIN_STATE
var _lat_prev_sent_ms : int = -1         # host SENT_AT_MS of newest packet in that pass
var _lat_max_seen_seq : int = -1         # mirrors the apply guard: counts truly-applied packets
var _lat_flush_ms : int = 0              # client clock of last summary print
var _lat_max_enemies : int = 0           # max enemies+bosses in one snapshot this window
# Pass-local accounting, reset by _lat_end_pass.
var _lat_pass_n : int = 0                # MAIN_STATE packets handled this pass
var _lat_pass_us : int = 0               # decode+apply us spent on them this pass
var _lat_pass_first_seq : int = -1
var _lat_pass_last_seq : int = -1
var _lat_pass_newest_sent_ms : int = -1
const LAT_FLUSH_INTERVAL_MS : int = 5000


static func _lat_pct(sorted_arr : Array, p : float) -> int:
	if sorted_arr.empty():
		return 0
	var idx = int(clamp(ceil(p * sorted_arr.size()) - 1, 0, sorted_arr.size() - 1))
	return int(sorted_arr[idx])


func _lat_flush_summary(now_ms : int) -> void:
	_lat_decode_samples.sort()
	_lat_apply_samples.sort()
	_lat_gap_samples.sort()
	_lat_jitter_samples.sort()
	_lat_bytes_samples.sort()
	print("BTLAT sum win_ms=%d n=%d applied=%d p50_dec_us=%d p95_dec_us=%d max_dec_us=%d p50_app_us=%d p95_app_us=%d max_app_us=%d maxdrain=%d backlogs=%d wasted=%d p50_gap_ms=%d p95_gap_ms=%d max_gap_ms=%d p95_jit_ms=%d enemies_max=%d p50_bytes=%d p95_bytes=%d max_bytes=%d" % [
		now_ms - _lat_flush_ms, _lat_packets, _lat_applied,
		_lat_pct(_lat_decode_samples, 0.5), _lat_pct(_lat_decode_samples, 0.95), _lat_pct(_lat_decode_samples, 1.0),
		_lat_pct(_lat_apply_samples, 0.5), _lat_pct(_lat_apply_samples, 0.95), _lat_pct(_lat_apply_samples, 1.0),
		_lat_max_drain, _lat_backlog_events, _lat_wasted_applies,
		_lat_pct(_lat_gap_samples, 0.5), _lat_pct(_lat_gap_samples, 0.95), _lat_pct(_lat_gap_samples, 1.0),
		_lat_pct(_lat_jitter_samples, 0.95),
		_lat_max_enemies,
		_lat_pct(_lat_bytes_samples, 0.5), _lat_pct(_lat_bytes_samples, 0.95), _lat_pct(_lat_bytes_samples, 1.0)])
	_lat_decode_samples.clear()
	_lat_apply_samples.clear()
	_lat_gap_samples.clear()
	_lat_jitter_samples.clear()
	_lat_bytes_samples.clear()
	_lat_applied = 0
	_lat_packets = 0
	_lat_max_drain = 0
	_lat_backlog_events = 0
	_lat_wasted_applies = 0
	_lat_max_enemies = 0
	_lat_flush_ms = now_ms


# Queue one MAIN_STATE packet and account for it in the current pass.
func _lat_queue_main_state(data : Dictionary, wire_bytes : int, decode_us : int) -> void:
	_lat_decode_samples.push_back(decode_us)
	_lat_pass_us += decode_us
	_lat_bytes_samples.push_back(wire_bytes)
	# Density: enemies + bosses ride as packed bytes (main.gd ENEMY_ROW_BYTES, 17 with the 1.2
	# facing byte) or, in older snapshots, flat 9-int rows (ENEMY_ROW_STRIDE).
	var lat_ec : int = 0
	var lat_rows = data.get("ENEMIES", null)
	if lat_rows != null:
		lat_ec = int(lat_rows.size() / (17 if lat_rows is PoolByteArray else 9))
	var lat_brows = data.get("BOSSES", null)
	if lat_brows != null:
		lat_ec += int(lat_brows.size() / (17 if lat_brows is PoolByteArray else 9))
	if lat_ec > _lat_max_enemies:
		_lat_max_enemies = lat_ec
	var lat_seq : int = int(data.get("SEQ", 0))
	var lat_app_t0 : int = Time.get_ticks_usec()
	_queue_game_state(data)
	var lat_app_us : int = Time.get_ticks_usec() - lat_app_t0
	_lat_apply_samples.push_back(lat_app_us)
	_lat_pass_us += lat_app_us
	_lat_pass_n += 1
	_lat_packets += 1
	if lat_seq > _lat_max_seen_seq:
		_lat_max_seen_seq = lat_seq
		_lat_applied += 1
	elif lat_seq <= 2:
		# fresh Main scene restarts SEQ at 1 each wave
		_lat_max_seen_seq = lat_seq
		_lat_applied += 1
	if _lat_pass_first_seq < 0:
		_lat_pass_first_seq = lat_seq
	_lat_pass_last_seq = lat_seq
	var lat_sent = data.get("SENT_AT_MS", -1)
	if lat_sent != null and int(lat_sent) > 0:
		_lat_pass_newest_sent_ms = int(lat_sent)


# Pass end: gap/jitter between MAIN_STATE-carrying passes, backlog events, summary.
func _lat_end_pass() -> void:
	if _lat_pass_n == 0:
		return
	var lat_now_ms : int = Time.get_ticks_msec()
	if _lat_prev_arrival_ms >= 0:
		var lat_gap_ms : int = lat_now_ms - _lat_prev_arrival_ms
		_lat_gap_samples.push_back(lat_gap_ms)
		if _lat_pass_newest_sent_ms > 0 and _lat_prev_sent_ms > 0:
			# both terms are same-clock deltas, so the host/client clock offset cancels
			_lat_jitter_samples.push_back(lat_gap_ms - (_lat_pass_newest_sent_ms - _lat_prev_sent_ms))
	_lat_prev_arrival_ms = lat_now_ms
	if _lat_pass_newest_sent_ms > 0:
		_lat_prev_sent_ms = _lat_pass_newest_sent_ms
	if _lat_pass_n > _lat_max_drain:
		_lat_max_drain = _lat_pass_n
	if _lat_pass_n > 1:
		_lat_backlog_events += 1
		_lat_wasted_applies += _lat_pass_n - 1
		print("BTLAT backlog n=%d pass_us=%d seq_first=%d seq_last=%d" % [_lat_pass_n, _lat_pass_us, _lat_pass_first_seq, _lat_pass_last_seq])
	_lat_pass_n = 0
	_lat_pass_us = 0
	_lat_pass_first_seq = -1
	_lat_pass_last_seq = -1
	_lat_pass_newest_sent_ms = -1
	if _lat_flush_ms == 0:
		_lat_flush_ms = lat_now_ms
	elif lat_now_ms - _lat_flush_ms >= LAT_FLUSH_INTERVAL_MS:
		_lat_flush_summary(lat_now_ms)
# --- end BTLAT ---------------------------------------------------------------------------

# Emitted when a join/host attempt is refused or cannot complete: a version/DLC/mod mismatch,
# a relay REJECT (no such room, room full, ...), an unreachable relay, or a host that never
# answered. `reason` is a human-readable, possibly multi-line description; the multiplayer
# menu shows it.
signal join_blocked (reason)

# Received a lobby chat, should be connected to lobby chat panels to display the new chat message.
signal game_lobby_chat_received (username, message)

# Generic message (types SELECTION_INTENT .. SHOP_RESYNC_REQUEST): sender_index is the sender's
# lobby index, or -1 when it is not (yet) on the roster.
signal net_message(message_type, data, sender_index)

# A player has entered or left the lobby
signal lobby_players_updated()
# Slots compacted away during character selection (indices as they were before removal).
signal lobby_roster_changed(removed_indices)
# A member left after the run was set up; its slot stays, flagged in left_players.
signal player_left_run(player_index)
# Roster / lock state changed (labels, slot controls).
signal lobby_slots_updated()

# Another player's shop cursor moved (a focus dictionary, see coop_shop.gd).
signal shop_focus_received(focus_dict, player_index)

signal client_shop_buy_item(item_string, player_index)
# 1.2: meca shop items need the buyer's effect choice; dismantle and meca upgrades are new.
signal client_shop_buy_item_choice(item_string, is_meca, effect_choice, player_index)
signal client_shop_dismantle_item(item_string, is_meca, player_index)
signal client_shop_meca_upgrade(weapon_index, upgraded_weapon_dict, player_index)

signal client_shop_reroll(player_index)

signal client_shop_go_button_pressed(current_state, player_index)

signal client_shop_lock_item(item_string, wave_value, player_index)

signal client_shop_unlock_item(item_string, player_index)

signal client_shop_combine_weapon(weapon_string, is_upgrade, player_index)

signal client_shop_discard_weapon(weapon_string, player_index)

signal client_shop_requested()

signal shop_lobby_update(shop_dict)

signal client_status_received(status_dict, player_index)

signal host_starts_round()

signal receive_leave_shop()

signal state_update(state_dict)

# Client-side: one chunk of enemy rows split out of a dense snapshot (MESSAGE_TYPE_ENEMY_ROWS).
signal enemy_rows(chunk_dict)

# Client-side: the sections split out of a dense snapshot (MESSAGE_TYPE_SIDE_STATE).
signal side_state(side_dict)

# Host side: a client asked for enemy spawn statics it never received (BTMISS backstop).
signal enemy_statics_requested(ids)

# Client-side: the host declared the run over (won=true: last wave cleared; false: every
# player died). delay = the host's own end-wave timer, so both screens flip together.
signal host_run_ended(won, delay)

signal state_events(events_dict)

# Client-side: one-shot cosmetic effects (MESSAGE_TYPE_FX_EVENTS), applied on arrival.
signal fx_events(fx_dict)

signal client_position(client_position_dict, player_index)

signal client_menu_focus(client_menu_focus_dict, player_index)

# Host: a client's press in the wave-end chooser (action: reroll | choose | take | discard |
# weapon, see CHOOSER_ACTION_TYPES).
signal client_chooser_action(action, data, player_index)

signal host_entered_shop()

func _ready():
	# The relay link must keep being polled while the tree is paused (pause menu, level-up
	# screens): a poll gap over RelayClient.SILENCE_TIMEOUT_MS reads as a dead relay.
	pause_mode = Node.PAUSE_MODE_PROCESS
	_latprof_enabled = "--bt-latprof" in OS.get_cmdline_args()
	if _latprof_enabled:
		print("BTLAT armed (client-side MAIN_STATE latency profiling)")

	var _err
	_err = relay.connect("welcomed", self, "_on_relay_welcomed")
	_err = relay.connect("rejected", self, "_on_relay_rejected")
	_err = relay.connect("member_joined", self, "_on_relay_member_joined")
	_err = relay.connect("member_left", self, "_on_relay_member_left")
	_err = relay.connect("room_closed", self, "_on_relay_room_closed")
	_err = relay.connect("data_received", self, "_on_relay_data")
	_err = relay.connect("connection_lost", self, "_on_relay_connection_lost")

	_connect_timer = Timer.new()
	_connect_timer.one_shot = true
	_err = _connect_timer.connect("timeout", self, "_connect_timer_timeout")
	add_child(_connect_timer)

	_status_timer = Timer.new()
	_err = _status_timer.connect("timeout", self, "_status_timer_timeout")
	add_child(_status_timer)
	_status_timer.start(STATUS_INTERVAL_S)

	_rejoin_timer = Timer.new()
	_rejoin_timer.one_shot = true
	_err = _rejoin_timer.connect("timeout", self, "_rejoin_tick")
	add_child(_rejoin_timer)

	_readmit_timer = Timer.new()
	_readmit_timer.wait_time = READMIT_INTERVAL_S
	_err = _readmit_timer.connect("timeout", self, "_flush_readmits")
	add_child(_readmit_timer)


# Client: the newest MAIN_STATE and enemy chunks wait here and are applied at most once per
# RENDERED frame (_process), not on every physics step. Under load Godot runs several
# physics steps per frame, and applying a 100+ enemy update in each made a slow frame slower
# still: 1.6.6-1.6.7 clients fell to 6-20 fps above ~110 enemies. Unreliable packets now
# arrive every tick instead of in reliable bursts, which fed that loop harder.
var _pending_state = null
var _pending_chunks := []
# Newest SIDE_STATE per PART since the last rendered frame. One tick's side sections can span
# several packets (main.gd _send_side_packets); keeping a single newest one dropped the others.
var _pending_sides := {}

func _queue_game_state(data : Dictionary) -> void:
	if _pending_state != null:
		_stash_superseded_state(_pending_state)
	_pending_state = data


func _process(_delta : float) -> void:
	if _pending_state != null:
		var state = _pending_state
		_pending_state = null
		_merge_superseded_state(state)
		_receive_game_state(state)
	if not _pending_chunks.empty():
		var batch = _pending_chunks
		_pending_chunks = []
		_emit_newest_enemy_chunks(batch)
	if not _pending_sides.empty():
		var sides = _pending_sides.values()
		_pending_sides = {}
		for side in sides:
			emit_signal("side_state", side)


func _physics_process(_delta : float) -> void:
	if relay.is_open():
		relay.poll()
		_net_rate_tick()
		if _latprof_enabled:
			_lat_end_pass()


# --- Room entry points ----------------------------------------------------------------------

# Create a room on the relay and become its host. Returns OK when the connection attempt
# started (the outcome arrives through the lobby scene change or join_blocked), else the
# ENet error.
func host_room(server : String, port : int, room : String, player_name : String) -> int:
	return _connect_room(server, port, room, player_name, "host")


# Join an existing room by code. Same return contract as host_room.
func join_room(server : String, port : int, room : String, player_name : String) -> int:
	return _connect_room(server, port, room, player_name, "join")


var _connecting_room : String = ""

# --- Mid-run reconnect state (see the "Mid-run reconnect" section at the end of this file) ---
const REJOIN_TOTAL_MS := 120000        # client: how long it keeps trying (the relay holds the seat 120 s)
const REJOIN_FIRST_DELAY_S := 0.5
const REJOIN_INTERVAL_S := 2.0
const REJOIN_ATTEMPT_STALE_MS := 8000  # an attempt older than this is abandoned for a fresh one
const READMIT_INTERVAL_S := 0.5
const READMIT_GIVE_UP_MS := 30000      # host: no main/shop scene for this long -> tell the client

var _rejoining : bool = false          # client: link lost mid-run, trying to get back in
var _rejoin_welcomed : bool = false    # client: reattached to the relay, waiting for the host's RESYNC
var _rejoin_lost_ms : int = 0
var _rejoin_attempt_ms : int = 0
var _rejoin_attempts : int = 0
var _rejoin_timer : Timer
var _rejoin_layer : CanvasLayer = null
var _rejoin_title : Label = null
var _rejoin_detail : Label = null
# Client: the RESYNC that rebuilt this run, kept until the new scene consumes it (take_resync_for).
var resync_state : Dictionary = {}
# Host: player index -> {id, name, since}; members that came back and wait for a scene that can
# take them (main mid-wave or the shop) before they are readmitted.
var _pending_readmits : Dictionary = {}
var _readmit_timer : Timer
# Host: per readmitted player index -- when it was readmitted, how many consecutive statuses
# reported a scene other than ours, and when we last re-sent its RESYNC (see _check_rescene).
const RESCENE_WATCH_MS := 30000
const RESCENE_MISMATCHES := 2
const RESCENE_MIN_INTERVAL_MS := 5000
var _readmitted_ms : Dictionary = {}
var _scene_mismatches : Dictionary = {}
var _rescene_sent_ms : Dictionary = {}


func _connect_room(server : String, port : int, room : String, player_name : String, role : String) -> int:
	if game_lobby_id > 0:
		leave_game_lobby()
	var code := room.strip_edges().to_upper()
	# A joiner coming back to the room it was in reattaches its old member id; a host never
	# has a token (the relay refuses a host HELLO for an existing room).
	var token := ""
	if role == "join" and code == _last_room:
		token = _last_token
	var hello := {
		"room": code,
		"name": player_name,
		"role": role,
		"compat": _local_compat(),
		"token": token,
	}
	last_reject_reason = ""
	_last_server = server
	_last_port = port
	_last_name = player_name
	_connecting_room = code
	print("BTLOBBY " + bt_ts() + "connecting to %s:%d room=%s role=%s name=%s" % [server, port, code, role, player_name])
	var err : int = relay.connect_to_relay(server, port, hello)
	if err != OK:
		last_reject_reason = "unreachable"
		return err
	_connect_timer.start(CONNECT_TIMEOUT_S)
	return OK


# Leave the room (graceful: the relay is told, nobody holds our seat for a rejoin).
func leave_game_lobby() -> void:
	_pending_state_events.clear()   # never leak buffered events into a future run
	Utils.remote_player_stats.clear()   # host-authoritative stat overrides die with the run
	left_players.clear()
	_kicked_ids.clear()
	_kick_resent_ms.clear()
	player_latencies.clear()
	_roster_seated = false
	_awaiting_roster = false
	_connect_timer.stop()
	_end_rejoin_state()
	for i in MAX_SLOTS:
		locked_slots[i] = false
	lobby_members.clear()
	lobby_member_names.clear()
	game_lobby_id = -1
	game_lobby_owner_id = -1
	current_room = ""
	relay.close(true)


# A lobby of one with no relay (harness --bt-solo, the menu's solo-test button): every
# host-side path runs on one machine. The caller changes to the character selection scene.
const SOLO_MEMBER_ID := 1000

func begin_solo_test(player_name : String) -> void:
	steam_id = SOLO_MEMBER_ID
	game_lobby_id = 1
	game_lobby_owner_id = steam_id
	lobby_members = [steam_id]
	lobby_member_names = [player_name]
	var options = $"/root/BrotogetherOptions"
	options.is_solo_test = true
	options.joining_multiplayer_lobby = true


func _enter_lobby_scene() -> void:
	_awaiting_roster = false
	_connect_timer.stop()
	$"/root/BrotogetherOptions".joining_multiplayer_lobby = true
	# Joins come from any screen (harness, menus), skipping the multiplayer menu that
	# normally clears these.
	CoopService.clear_coop_players()
	print("Changing to Character Selection Screen...")
	var _error = get_tree().change_scene(MenuData.character_selection_scene)


# Report a refused/failed attempt to enter a room and drop whatever we got into.
func _fail_join(code : String, text : String) -> void:
	last_reject_reason = code
	leave_game_lobby()
	$"/root/BrotogetherOptions".joining_multiplayer_lobby = false
	emit_signal("join_blocked", text)


func _connect_timer_timeout() -> void:
	if game_lobby_id > 0 and not _awaiting_roster:
		return
	if game_lobby_id > 0:
		_fail_join("host_silent", "The host did not answer. Check that the room is still open and try again.")
	else:
		relay.close(false)
		last_reject_reason = "unreachable"
		emit_signal("join_blocked", "Could not reach the relay server. Check the address and your connection.")


# --- Relay events ---------------------------------------------------------------------------

func _on_relay_welcomed(my_id : int, host_id : int, token : String, rejoined : bool, members : Array, host_compat : Dictionary) -> void:
	if _rejoining:
		_on_rejoin_welcomed(my_id, host_id, token, rejoined, members)
		return
	_connect_timer.stop()
	steam_id = my_id
	game_lobby_owner_id = host_id
	game_lobby_id = 1
	current_room = _connecting_room
	_last_room = current_room
	_last_token = token
	run_ended_by_host = false
	left_players.clear()
	_kicked_ids.clear()
	_kick_resent_ms.clear()
	_roster_seated = false
	print("BTLOBBY " + bt_ts() + "welcomed room=%s id=%d host=%d members=%d" % [current_room, my_id, host_id, members.size()])
	if my_id == host_id:
		lobby_members = [steam_id]
		lobby_member_names = [_member_name(members, steam_id)]
		_lobby_open = true
		_publish_roster()
		_enter_lobby_scene()
		return
	# A client keeps no seat of its own: it enters the lobby when the host's ROSTER seats it.
	var reason := compat_mismatch_reason_for(host_compat)
	if reason != "":
		print("BTLOBBY " + bt_ts() + "refusing room %s, incompatible: %s" % [current_room, reason.replace("\n", " | ")])
		_fail_join("incompatible", reason)
		return
	lobby_members.clear()
	lobby_member_names.clear()
	_awaiting_roster = true
	_connect_timer.start(CONNECT_TIMEOUT_S)


func _member_name(members : Array, member_id : int) -> String:
	for entry in members:
		if entry is Dictionary and int(entry.get("id", -1)) == member_id:
			return str(entry.get("name", ""))
	return _last_name


func _on_relay_rejected(reason : String, detail : String) -> void:
	if _rejoining:
		_on_rejoin_rejected(reason, detail)
		return
	_connect_timer.stop()
	game_lobby_id = -1
	last_reject_reason = reason
	print("BTLOBBY " + bt_ts() + "relay rejected: %s (%s)" % [reason, detail])
	emit_signal("join_blocked", _reject_text(reason, detail))


func _reject_text(reason : String, detail : String) -> String:
	match reason:
		"bad_hello":
			return "The relay server did not understand this client."
		"proto_mismatch":
			return "This version of Brotatogether is not compatible with the relay server. Update the mod."
		"bad_room_code":
			return "Room codes are 4 to 12 letters or digits."
		"room_taken":
			return "That room code is already in use. Pick another one."
		"no_such_room":
			return "No room with that code on the server."
		"room_full":
			return "That room is full."
		"server_full":
			return "The relay server is full. Try again in a minute."
		"hello_timeout":
			return "The relay server did not receive the request in time. Try again."
	if detail != "":
		return "Refused by the relay server: %s (%s)" % [reason, detail]
	return "Refused by the relay server: %s" % reason


# Only the host seats or refuses a newcomer; clients learn the roster from the host.
func _on_relay_member_joined(member_id : int, member_name : String, rejoined : bool) -> void:
	print("%s has joined the room." % member_name)
	if not is_host():
		return
	if rejoined and not _lobby_open and lobby_members.has(member_id) and not _kicked_ids.has(member_id):
		# A seated member reattached with its token while the run is on: not a newcomer.
		_host_queue_readmit(member_id, member_name)
	else:
		_host_admit(member_id, member_name)


func _on_relay_member_left(member_id : int) -> void:
	if not is_host():
		return
	var idx := get_lobby_index_for_player(member_id)
	var member_name : String = lobby_member_names[idx] if idx >= 0 and idx < lobby_member_names.size() else str(member_id)
	print(bt_ts() + "%s has left the room (run_ended_by_host=%s)." % [member_name, str(run_ended_by_host)])
	_host_member_left(member_id, member_name)


# The relay closed the room: the host left (or the relay is shutting down).
func _on_relay_room_closed(_reason : String) -> void:
	if game_lobby_id <= 0:
		return
	_return_to_menu("Host left the lobby")


func _on_relay_connection_lost() -> void:
	_connect_timer.stop()
	print("BTNET " + bt_ts() + "lost the relay connection (in room=%s host=%s)" % [str(game_lobby_id > 0), str(is_host())])
	if game_lobby_id <= 0:
		# Never made it into a room: the relay is unreachable.
		last_reject_reason = "unreachable"
		emit_signal("join_blocked", "Could not reach the relay server. Check the address and your connection.")
		return
	if not run_ended_by_host and _can_auto_rejoin():   # after the run there is nothing to rejoin
		_start_rejoin()
		return
	_return_to_menu("Lost the connection to the relay server")


func _return_to_menu(message : String) -> void:
	print("BTLOBBY " + bt_ts() + "back to the menu: " + message)
	pending_system_messages.push_back(message)
	leave_game_lobby()
	$"/root/BrotogetherOptions".joining_multiplayer_lobby = false
	var _error = get_tree().change_scene("res://mods-unpacked/Pasha-Brotatogether/ui/multiplayer_menu.tscn")


# --- Roster helpers ----------------------------------------------------------------------

func _roster_open_slot_count() -> int:
	var open := 0
	for i in MAX_SLOTS:
		if i >= lobby_members.size() and not locked_slots[i]:
			open += 1
	return open


# Host: the seat a returning player takes back -- the first seat that left mid-run under that
# name -- or -1.
func _left_seat_named(member_name : String) -> int:
	for idx in left_players.keys():
		if idx > 0 and idx < lobby_member_names.size() and lobby_member_names[idx] == member_name:
			return idx
	return -1


# Host: broadcast the roster (member ids, names, left, locked) to every other member.
func _publish_roster() -> void:
	if not is_host() or game_lobby_id <= 0:
		return
	var left := []
	for idx in left_players.keys():
		left.push_back(int(idx))
	var data := {
		"SLOTS": lobby_members.duplicate(),
		"NAMES": lobby_member_names.duplicate(),
		"LEFT": left,
		"LOCKED": locked_slots.duplicate(),
		"OPEN": _lobby_open,
	}
	send_p2p_packet(data, MessageType.MESSAGE_TYPE_ROSTER)
	emit_signal("lobby_slots_updated")


# Rebuild lobby_members / lobby_member_names / left_players / locked_slots from a ROSTER
# message. False when it carries no seated member.
func _apply_roster(data : Dictionary) -> bool:
	var slots = data.get("SLOTS", [])
	var names = data.get("NAMES", [])
	if not slots is Array or slots.empty():
		return false
	lobby_members.clear()
	lobby_member_names.clear()
	for i in slots.size():
		lobby_members.push_back(int(slots[i]))
		lobby_member_names.push_back(str(names[i]) if names is Array and i < names.size() else "Player")
	left_players.clear()
	var left = data.get("LEFT", [])
	if left is Array:
		for idx in left:
			left_players[int(idx)] = true
	var locked = data.get("LOCKED", [])
	for i in MAX_SLOTS:
		locked_slots[i] = locked is Array and i < locked.size() and bool(locked[i])
	return true


# Client: the host changed the roster -- re-derive it and react. The first roster that seats
# us moves us into the lobby scene.
func _receive_roster(data : Dictionary, sender_id : int) -> void:
	if is_host() or sender_id != game_lobby_owner_id:
		return
	var before := lobby_members.duplicate()
	var before_left := left_players.duplicate()
	if not _apply_roster(data):
		return
	emit_signal("lobby_slots_updated")
	if not lobby_members.has(steam_id):
		# A roster published before the host admitted us (or for another reason) can lack us.
		# Only a roster that once held us and now does not means we were removed; until then
		# keep waiting for the one that seats us (or the host's KICKED).
		if _roster_seated:
			_kicked_out("Removed from the lobby")
		return
	if not _roster_seated:
		_roster_seated = true
		print("BTLOBBY " + bt_ts() + "seated in slot %d of %d" % [get_my_index(), lobby_members.size()])
		if bool(data.get("OPEN", true)):
			_enter_lobby_scene()
		else:
			_await_resume()
		return
	var removed := []
	for i in before.size():
		if not lobby_members.has(before[i]):
			removed.push_back(i)
	if removed.size() > 0:
		emit_signal("lobby_roster_changed", removed)
	elif lobby_members.size() > before.size():
		emit_signal("lobby_players_updated")
	for idx in left_players.keys():
		if not before_left.has(idx):
			emit_signal("player_left_run", idx)


# Locks are positional while slots are empty (the host clicks a specific slot), but seating is
# always compact (player index = roster order), so after any seat change the open-seat COUNT is
# what survives: the first `open_count` empty slots are open, the rest locked.
func _normalize_locks(open_count : int) -> void:
	var size := lobby_members.size()
	for i in MAX_SLOTS:
		if i < size:
			locked_slots[i] = false
		else:
			locked_slots[i] = (i - size) >= open_count


# Host: seat or refuse a member the relay just let into the room.
func _host_admit(member_id : int, member_name : String) -> void:
	if member_id == steam_id:
		return
	if lobby_members.has(member_id):
		# Same member re-entering (rejoin with its token) while its old session is still on
		# the roster: keep the slot, republish so the new session gets its roster, and let
		# the selection screen rebuild.
		print("BTLOBBY " + bt_ts() + "re-seated %s in slot %d" % [member_name, get_lobby_index_for_player(member_id)])
		_publish_roster()
		emit_signal("lobby_players_updated")
		return
	var reason := ""
	if _kicked_ids.has(member_id):
		reason = "You were removed from this lobby"
	elif not _lobby_open:
		var seat := _left_seat_named(member_name)
		if seat > 0:
			# Back after its game restarted (crash, freeze, quit): the relay token died with the
			# old process, so it arrives as a newcomer. Same name as a seat that left: its seat.
			lobby_members[seat] = member_id
			print("BTLOBBY " + bt_ts() + "%s is back for slot %d" % [member_name, seat])
			_host_queue_readmit(member_id, member_name)
			return
		if lobby_member_names.has(member_name):
			reason = "Your previous connection is still open on the server. Try Join again in 30 seconds."
		else:
			reason = "The game is already in progress"
	elif _roster_open_slot_count() <= 0:
		reason = "The lobby is full"
	if reason != "":
		print("BTLOBBY " + bt_ts() + "refusing %s: %s" % [member_name, reason])
		_kick(member_id, reason)
		return
	var open_before := _roster_open_slot_count()
	lobby_members.push_back(member_id)
	lobby_member_names.push_back(member_name)
	_normalize_locks(open_before - 1)   # the newcomer took one open seat
	print("BTLOBBY " + bt_ts() + "seated %s in slot %d" % [member_name, lobby_members.size() - 1])
	_publish_roster()
	emit_signal("lobby_players_updated")


# Host: a member is gone. During character selection the slot is compacted away; once the run
# is set up (lobby closed) indexes must stay stable, so the slot stays and is flagged.
func _host_member_left(member_id : int, member_name : String) -> void:
	var idx := get_lobby_index_for_player(member_id)
	if idx <= 0:
		return
	_pending_readmits.erase(idx)
	if _lobby_open:
		var open_before := _roster_open_slot_count()
		lobby_members.remove(idx)
		lobby_member_names.remove(idx)
		_normalize_locks(open_before + 1)   # the vacated seat is open again
		_publish_roster()
		print("BTLOBBY " + bt_ts() + "%s left slot %d (compacted)" % [member_name, idx])
		emit_signal("lobby_roster_changed", [idx])
	else:
		left_players[idx] = true
		_publish_roster()
		print("BTLOBBY " + bt_ts() + "%s left slot %d mid-run" % [member_name, idx])
		emit_signal("player_left_run", idx)


# Host: eject a member. The relay has no kick, so the client is told to leave and its id is
# refused for the rest of this room's life.
func _kick(member_id : int, reason : String) -> void:
	_kicked_ids[member_id] = true
	send_p2p_packet({"REASON": reason}, MessageType.MESSAGE_TYPE_KICKED, member_id)
	var idx := get_lobby_index_for_player(member_id)
	if idx > 0:
		var open_before := _roster_open_slot_count()
		lobby_members.remove(idx)
		lobby_member_names.remove(idx)
		_normalize_locks(open_before + 1)
		_publish_roster()
		emit_signal("lobby_roster_changed", [idx])


# UI entry point (host): kick the player in a slot.
func kick_player(player_index : int) -> void:
	if not is_host() or player_index <= 0 or player_index >= lobby_members.size():
		return
	_kick(lobby_members[player_index], "You were removed from the lobby by the host")


# UI entry point (host): close / open an empty slot. Occupied slots cannot be locked.
func set_slot_locked(slot : int, locked : bool) -> void:
	if not is_host() or slot <= 0 or slot >= MAX_SLOTS or slot < lobby_members.size():
		return
	locked_slots[slot] = locked
	_publish_roster()


func _receive_kicked(data : Dictionary, sender_id : int) -> void:
	if is_host() or sender_id != game_lobby_owner_id:
		return
	_kicked_out(str(data.get("REASON", "Removed from the lobby")))


func _kicked_out(reason : String) -> void:
	pending_system_messages.push_back(reason)
	leave_game_lobby()
	$"/root/BrotogetherOptions".joining_multiplayer_lobby = false
	var _error = get_tree().change_scene("res://mods-unpacked/Pasha-Brotatogether/ui/multiplayer_menu.tscn")


# --- Lobby chat and status --------------------------------------------------------------------

# Host and clients: broadcast a line to the room and show it locally too.
func send_lobby_chat_message(message : String) -> void:
	if game_lobby_id <= 0:
		return
	var my_name := _my_name()
	send_p2p_packet({"NAME": my_name, "TEXT": message}, MessageType.MESSAGE_TYPE_LOBBY_CHAT)
	emit_signal("game_lobby_chat_received", my_name, message)


func _my_name() -> String:
	var idx := get_my_index()
	if idx >= 0 and idx < lobby_member_names.size():
		return str(lobby_member_names[idx])
	return _last_name


func _receive_lobby_chat(data : Dictionary, sender_id : int) -> void:
	var idx := get_lobby_index_for_player(sender_id)
	var sender_name := str(data.get("NAME", "Player"))
	if idx >= 0 and idx < lobby_member_names.size():
		sender_name = str(lobby_member_names[idx])
	emit_signal("game_lobby_chat_received", sender_name, str(data.get("TEXT", "")))


func _status_timer_timeout() -> void:
	if game_lobby_id <= 0 or not relay.is_open():
		return
	if is_host():
		_send_player_statuses()
	else:
		var scene = get_tree().current_scene
		send_p2p_packet({
			"CURRENT_SCENE": scene.name if scene != null else "",
			"RTT_MS": relay.rtt_ms,
		}, MessageType.MESSAGE_TYPE_STATUS, game_lobby_owner_id)


# Host: a client's 1 Hz status. Its RTT to the relay plus ours is the client<->host latency.
func _receive_status(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		return
	var idx := get_lobby_index_for_player(sender_id)
	if idx < 0:
		return
	player_latencies[idx] = int(float(data.get("RTT_MS", 0.0)) + relay.rtt_ms)
	emit_signal("client_status_received", data, idx)
	_check_rescene(idx, str(data.get("CURRENT_SCENE", "")))


func _send_player_statuses() -> void:
	if game_lobby_id == -1 or game_lobby_owner_id == -1:
		print("WARNING - Attempting to send player latencies to unknown lobby or unknown lobby owner")
		return

	if game_lobby_owner_id != steam_id:
		print("WARNING - Attempting to send player latencies when not the lobby owner")
		return

	send_p2p_packet({"PLAYER_LATENCIES": player_latencies}, MessageType.MESSAGE_TYPE_PLAYER_STATUS)


func _receive_player_statuses(data : Dictionary) -> void:
	if not data.has("PLAYER_LATENCIES"):
		print("WARNING - player statuses returned without latencies")
		return

	player_latencies = data["PLAYER_LATENCIES"]


# --- Version / DLC / mod compatibility gate --------------------------------------------------

# This client's game version (e.g. "1.1.15.4").
func _compat_game_version() -> String:
	return str(ProgressData.VERSION)


# Sorted comma-joined ACTIVE dlc ids (owned; 1.2 has no per-DLC deactivation) -- the content the game is
# actually running. A peer missing or deactivating any of these would desync.
func _compat_dlc_string() -> String:
	var ids := []
	# 1.2 dropped get_active_dlc_ids(); every owned DLC is active (is_dlc_available_and_active
	# == is_dlc_available), and available_dlc_ids is the owned list.
	for dlc_id in ProgressData.available_dlc_ids:
		ids.push_back(str(dlc_id))
	ids.sort()
	return PoolStringArray(ids).join(",")


# Sorted comma-joined "mod_id:version" for every loaded mod.
func _compat_mods_string() -> String:
	var entries := []
	var all_mods : Dictionary = ModLoaderMod.get_mod_data_all()
	for mod_id in all_mods:
		var md = all_mods[mod_id]
		var ver := "?"
		if md != null and md.manifest != null:
			ver = str(md.manifest.version_number)
		entries.push_back("%s:%s" % [str(mod_id), ver])
	entries.sort()
	return PoolStringArray(entries).join(",")



# This client's compatibility fingerprint, sent in the relay HELLO. The host's copy comes back
# in WELCOME (host_compat) and is checked by compat_mismatch_reason_for, so a client whose game
# version, active-DLC set or loaded-mod set (id:version) differs is refused before the run
# starts and a version/content skew can never desync a co-op game.
func _local_compat() -> Dictionary:
	return {
		"game": _compat_game_version(),
		"dlc": _compat_dlc_string(),
		"mods": _compat_mods_string(),
	}


# "" if this client is compatible with the host (host_compat = the host's _local_compat()),
# else a multi-line description of every mismatch (game version, DLC, mods). A host that sent
# no fingerprint (older Brotatogether) is also incompatible.
func compat_mismatch_reason_for(host_compat : Dictionary) -> String:
	var host_version := str(host_compat.get("game", ""))
	var host_dlc := str(host_compat.get("dlc", ""))
	var host_mods := str(host_compat.get("mods", ""))

	if host_version == "" and host_dlc == "" and host_mods == "":
		return "The host is running an older version of Brotatogether without compatibility checking. Both players must update to the same version."

	var problems := []
	if host_version != _compat_game_version():
		problems.push_back("Game version differs -- host: %s, you: %s" % [host_version, _compat_game_version()])

	var dlc_diff := _diff_id_lists(host_dlc, _compat_dlc_string())
	if dlc_diff != "":
		problems.push_back("DLC differs -- " + dlc_diff)

	var mods_diff := _diff_mods(host_mods, _compat_mods_string())
	if mods_diff != "":
		problems.push_back("Mods differ -- " + mods_diff)

	return PoolStringArray(problems).join("\n")


# Diff two comma-joined id lists into "host has [X] you lack; you have [Y] host lacks".
func _diff_id_lists(host_csv : String, mine_csv : String) -> String:
	var host_set := {}
	for i in host_csv.split(",", false):
		host_set[i] = true
	var mine_set := {}
	for i in mine_csv.split(",", false):
		mine_set[i] = true
	var host_only := []
	for i in host_set:
		if not mine_set.has(i):
			host_only.push_back(i)
	var mine_only := []
	for i in mine_set:
		if not host_set.has(i):
			mine_only.push_back(i)
	return _format_diff(host_only, mine_only, [])


func _parse_mods(csv : String) -> Dictionary:
	var d := {}
	for entry in csv.split(",", false):
		var idx = entry.find(":")
		if idx == -1:
			d[entry] = ""
		else:
			d[entry.substr(0, idx)] = entry.substr(idx + 1)
	return d


# Diff two "id:version" mod lists: present-on-one-side plus same-id/different-version.
func _diff_mods(host_csv : String, mine_csv : String) -> String:
	var host := _parse_mods(host_csv)
	var mine := _parse_mods(mine_csv)
	var host_only := []
	var mine_only := []
	var ver_diff := []
	for id in host:
		if not mine.has(id):
			host_only.push_back(id)
		elif mine[id] != host[id]:
			ver_diff.push_back("%s (host %s, you %s)" % [id, host[id], mine[id]])
	for id in mine:
		if not host.has(id):
			mine_only.push_back(id)
	return _format_diff(host_only, mine_only, ver_diff)


func _format_diff(host_only : Array, mine_only : Array, ver_diff : Array) -> String:
	if host_only.empty() and mine_only.empty() and ver_diff.empty():
		return ""
	var parts := []
	if not host_only.empty():
		host_only.sort()
		parts.push_back("host has [%s] you lack" % PoolStringArray(host_only).join(", "))
	if not mine_only.empty():
		mine_only.sort()
		parts.push_back("you have [%s] host lacks" % PoolStringArray(mine_only).join(", "))
	if not ver_diff.empty():
		ver_diff.sort()
		parts.push_back("version mismatch: %s" % PoolStringArray(ver_diff).join(", "))
	return PoolStringArray(parts).join("; ")


# --- Wire ----------------------------------------------------------------------------------

# Message types that carry no per-room meaning here: dispatch only forwards them through
# net_message (see net/selection_sync.gd and the co-op shop).
const GENERIC_TYPES := [
	MessageType.MESSAGE_TYPE_SELECTION_INTENT,
	MessageType.MESSAGE_TYPE_SELECTION_STATE,
	MessageType.MESSAGE_TYPE_SELECTION_COMPLETE,
	MessageType.MESSAGE_TYPE_SCENE_READY,
	MessageType.MESSAGE_TYPE_DIFFICULTY_STATE,
	MessageType.MESSAGE_TYPE_DIFFICULTY_CHOSEN,
	MessageType.MESSAGE_TYPE_SHOP_RESYNC_REQUEST,
]

# High-rate absolute state: unreliable, newest wins.
const STATE_TYPES := [
	MessageType.MESSAGE_TYPE_MAIN_STATE,
	MessageType.MESSAGE_TYPE_ENEMY_ROWS,
	MessageType.MESSAGE_TYPE_SIDE_STATE,
	MessageType.MESSAGE_TYPE_CLIENT_POSITION,
	MessageType.MESSAGE_TYPE_STATUS,
	MessageType.MESSAGE_TYPE_FX_EVENTS,
]

# One-shot deltas that must arrive: reliable, on their own stream so a stalled control
# message cannot hold them back (and the other way round).
const EVENT_TYPES := [
	MessageType.MESSAGE_TYPE_MAIN_STATE_EVENTS,
	MessageType.MESSAGE_TYPE_ENEMY_STATICS_REQUEST,
]


func _channel_for(message_type : int) -> int:
	if message_type in STATE_TYPES:
		return RelayClient.CH_STATE
	if message_type in EVENT_TYPES:
		return RelayClient.CH_EVENTS
	return RelayClient.CH_CONTROL


# Sends data to a recipient (a member id) or to all others if target_id is -1. The relay
# channel follows from the message type (_channel_for).
func send_p2p_packet(data : Dictionary, message_type : int, target_id : int = -1) -> void:
	_send(data, message_type, target_id, _channel_for(message_type))


# Generic send for the selection / difficulty / shop-resync messages. target_index is a
# lobby index (-1 = every other member).
func send_message(message_type : int, data : Dictionary, target_index : int = -1, channel : int = RelayClient.CH_CONTROL) -> void:
	var target_id := -1
	if target_index >= 0:
		if target_index >= lobby_members.size():
			return
		target_id = lobby_members[target_index]
	_send(data, message_type, target_id, channel)


# Payload layout: u8 message type, u8 flags (FLAG_GZIP), body = var2bytes(data), gzipped only
# when it is at least GZIP_MIN_BYTES.
func _send(data : Dictionary, message_type : int, target_id : int, channel : int) -> void:
	if game_lobby_id == -1:
		return
	if target_id != -1 and target_id == steam_id:
		print("WARNING - Attempting to send data to myself:\n", data)
		return

	var raw : PoolByteArray = var2bytes(data)
	var payload := PoolByteArray([message_type, 0])
	if raw.size() >= GZIP_MIN_BYTES:
		payload[1] = FLAG_GZIP
		payload.append_array(raw.compress(File.COMPRESSION_GZIP))
	else:
		payload.append_array(raw)
	last_packet_bytes = payload.size()

	if channel == RelayClient.CH_STATE and last_packet_bytes > UNRELIABLE_MAX_BYTES:
		oversize_unreliable += 1
		if oversize_unreliable == 1 or oversize_unreliable % OVERSIZE_LOG_EVERY == 0:
			print("BTNET oversize unreliable #%d type=%d bytes=%d" % [oversize_unreliable, message_type, last_packet_bytes])

	if message_type == MessageType.MESSAGE_TYPE_SELECTION_COMPLETE and is_host() and str(data.get("SCREEN", "")) == "character":
		# The run is being set up: nobody may take a seat from now on.
		_lobby_open = false

	if not relay.is_open():
		return
	relay.send(0 if target_id == -1 else target_id, channel, payload)
	_net_count(_net_tx, message_type, payload.size())


func _net_count(table : Dictionary, message_type : int, bytes : int) -> void:
	var entry = table.get(message_type)
	if entry == null:
		table[message_type] = [1, bytes]
	else:
		entry[0] += 1
		entry[1] += bytes


# "type:messages/kB" for the three heaviest types of a window.
func _net_top(table : Dictionary) -> String:
	# Scalar keys (bytes * 256 + type): Godot 3's Array.sort() does not order arrays of arrays.
	# The message type is a u8 on the wire, so 256 is a safe radix.
	var rows := []
	for message_type in table:
		rows.push_back(table[message_type][1] * 256 + message_type)
	rows.sort()
	rows.invert()
	var names : Array = MessageType.keys()
	var parts := []
	for i in int(min(3, rows.size())):
		var message_type : int = rows[i] % 256
		var short_name : String = str(names[message_type]).replace("MESSAGE_TYPE_", "")
		parts.push_back("%s:%d/%dkB" % [short_name, table[message_type][0], table[message_type][1] / 1024])
	return PoolStringArray(parts).join(",")


func _net_rate_tick() -> void:
	var now := OS.get_ticks_msec()
	if _net_rate_start_ms == 0:
		_net_rate_start_ms = now
		return
	var span := now - _net_rate_start_ms
	if span < NET_RATE_WINDOW_MS:
		return
	var tx_bytes := 0
	var rx_bytes := 0
	for message_type in _net_tx:
		tx_bytes += _net_tx[message_type][1]
	for message_type in _net_rx:
		rx_bytes += _net_rx[message_type][1]
	if game_lobby_id > 0:
		print("BTNET rate %stx=%dkB/s rx=%dkB/s rtt=%d top_tx=[%s] top_rx=[%s]" % [bt_ts(), tx_bytes * 1000 / span / 1024, rx_bytes * 1000 / span / 1024, int(relay.rtt_ms), _net_top(_net_tx), _net_top(_net_rx)])
	_net_tx.clear()
	_net_rx.clear()
	_net_rate_start_ms = now


func _on_relay_data(sender_id : int, _channel : int, payload : PoolByteArray) -> void:
	if payload.size() < 3:
		return
	var message_type := int(payload[0])
	if message_type >= MessageType.size():
		return
	# Only the host we joined or a seated roster member may drive our state.
	if sender_id != game_lobby_owner_id and get_lobby_index_for_player(sender_id) == -1:
		# A refused/kicked client may keep talking to us: answer with the kick again until it
		# leaves (rate-limited), in case the first KICKED was sent before it was listening.
		if is_host() and _kicked_ids.has(sender_id):
			var now_ms := OS.get_ticks_msec()
			if now_ms - int(_kick_resent_ms.get(sender_id, -100000)) >= 2000:
				_kick_resent_ms[sender_id] = now_ms
				send_p2p_packet({"REASON": "You were removed from this lobby"}, MessageType.MESSAGE_TYPE_KICKED, sender_id)
		return

	var lat_on : bool = _latprof_enabled and message_type == MessageType.MESSAGE_TYPE_MAIN_STATE
	var lat_t0 : int = Time.get_ticks_usec() if lat_on else 0
	var body : PoolByteArray = RelayClient.tail(payload, 2)
	if int(payload[1]) & FLAG_GZIP:
		body = body.decompress_dynamic(-1, File.COMPRESSION_GZIP)
	var data = bytes2var(body, false)
	if not data is Dictionary:
		return
	var lat_decode_us : int = Time.get_ticks_usec() - lat_t0 if lat_on else 0

	_net_count(_net_rx, message_type, payload.size())
	_dispatch(message_type, data, sender_id, payload.size(), lat_decode_us)


func _dispatch(message_type : int, data : Dictionary, sender_id : int, wire_bytes : int, lat_decode_us : int) -> void:
	if message_type == MessageType.MESSAGE_TYPE_PLAYER_STATUS:
		_receive_player_statuses(data)
	elif message_type == MessageType.MESSAGE_TYPE_ROSTER:
		_receive_roster(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_LOBBY_CHAT:
		_receive_lobby_chat(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_STATUS:
		_receive_status(data, sender_id)
	elif message_type in GENERIC_TYPES:
		emit_signal("net_message", message_type, data, get_lobby_index_for_player(sender_id))

	# Shop channels
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_LOBBY_UPDATE:
		_receive_shop_update(data)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_WEAPON_DISCARD:
		_receive_shop_weapon_discard(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_BUY_ITEM:
		_receive_shop_buy_item(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_REROLL:
		_receive_shop_reroll(sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_COMBINE_WEAPON:
		_receive_shop_combine_weapon(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_GO_BUTTON_UPDATED:
		_receive_shop_go_button_pressed(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_LOCK_ITEM:
		_receive_shop_lock_item(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_UNLOCK_ITEM:
		_receive_shop_unlock_item(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_HOST_ROUND_START:
		_receive_host_round_start()
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_INVENTORY_ITEM_FOCUS:
		_receive_shop_focus(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_LEAVE_SHOP:
		_receive_leave_shop()

	# Main scene channels
	elif message_type == MessageType.MESSAGE_TYPE_MAIN_STATE:
		# Queued, applied at most once per rendered frame; a snapshot it replaces has its
		# spawn statics carried forward (_queue_game_state).
		if _latprof_enabled:
			_lat_queue_main_state(data, wire_bytes, lat_decode_us)
		else:
			_queue_game_state(data)
	elif message_type == MessageType.MESSAGE_TYPE_MAIN_STATE_EVENTS:
		_receive_game_events(data)
	elif message_type == MessageType.MESSAGE_TYPE_FX_EVENTS:
		# Not buffered like state_events: effects that land during a scene load are dropped.
		if not is_host():
			emit_signal("fx_events", data)
	elif message_type == MessageType.MESSAGE_TYPE_ENEMY_ROWS:
		# Collected, not applied: only the newest SEQ's chunks go out (_emit_newest_enemy_chunks).
		if not is_host():
			_pending_chunks.push_back(data)
	elif message_type == MessageType.MESSAGE_TYPE_SIDE_STATE:
		# Absolute state like MAIN_STATE: only the newest copy of each part matters.
		if not is_host():
			var part = str(data.get("PART", ""))
			if not _pending_sides.has(part) or int(data.get("SEQ", 0)) > int(_pending_sides[part].get("SEQ", 0)):
				_pending_sides[part] = data
	elif message_type == MessageType.MESSAGE_TYPE_CLIENT_POSITION:
		_receive_client_position(data, sender_id)

	## Post-wave menu channels
	elif message_type == MessageType.MESSAGE_TYPE_CLIENT_FOCUS_MAIN_SCENE:
		_receive_client_menu_focus(data, sender_id)
	elif CHOOSER_ACTION_BY_TYPE.has(message_type):
		_receive_chooser_action(CHOOSER_ACTION_BY_TYPE[message_type], data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_HOST_ENTERED_SHOP:
		_receive_host_entered_shop()
	elif message_type == MessageType.MESSAGE_TYPE_ENEMY_STATICS_REQUEST:
		_receive_enemy_statics_request(data)
	elif message_type == MessageType.MESSAGE_TYPE_RUN_ENDED:
		_receive_run_ended(data)
	elif message_type == MessageType.MESSAGE_TYPE_KICKED:
		_receive_kicked(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_DISMANTLE_ITEM:
		_receive_shop_dismantle_item(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_SHOP_MECA_UPGRADE:
		_receive_shop_meca_upgrade(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_RESYNC:
		_receive_resync(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_RUN_RESTART:
		_receive_run_restart(data, sender_id)
	elif message_type == MessageType.MESSAGE_TYPE_BACK_TO_LOBBY:
		_receive_back_to_lobby(sender_id)


# Wall-clock stamp for lobby log lines ("[HH:MM:SS.mmm] "), so the two machines' logs can
# be lined up after a run (godot.log has no timestamps of its own).
func bt_ts() -> String:
	var t = OS.get_time()
	return "[%02d:%02d:%02d.%03d] " % [t.hour, t.minute, t.second, OS.get_system_time_msecs() % 1000]


func is_host() -> bool:
	return game_lobby_owner_id == steam_id



# returns -1 if the player isn't in the lobby
func get_lobby_index_for_player(player_id : int) -> int:
	for index in lobby_members.size():
		if lobby_members[index] == player_id:
			return index

	return -1


func request_shop_update(changed_shop_player_indeces : Array = []) -> void:
	emit_signal("client_shop_requested", changed_shop_player_indeces)


func send_shop_update(shop_data : Dictionary) -> void:
	send_p2p_packet(shop_data, MessageType.MESSAGE_TYPE_SHOP_LOBBY_UPDATE)


func _receive_shop_update(data : Dictionary) -> void:
	emit_signal("shop_lobby_update", data)


# Client: asks the host for this player's GO state (true = ready). The host applies it only if it
# changes anything (coop_shop.gd _bt_set_go); its next shop packet brings the state back.
func shop_go_button_pressed(pressed : bool) -> void:
	send_p2p_packet({"CURRENT_STATE": pressed}, MessageType.MESSAGE_TYPE_SHOP_GO_BUTTON_UPDATED, game_lobby_owner_id)


func _receive_shop_go_button_pressed(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop go button press as non-host, ignroing; data:", data)
		return

	if not data.has("CURRENT_STATE"):
		print("WARNING - received shop go button press without CURRENT_STATE; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	emit_signal("client_shop_go_button_pressed", data["CURRENT_STATE"], player_index)


# Client -> host: buy a shop offer (its meca effect choice rides along).
func shop_buy_item(item_string : String, is_meca : bool = false, effect_choice : int = -1) -> void:
	var data = {
		"ITEM": item_string,
		"MECA": is_meca,
		"CHOICE": effect_choice,
	}
	send_p2p_packet(data, MessageType.MESSAGE_TYPE_SHOP_BUY_ITEM, game_lobby_owner_id)


func _receive_shop_buy_item(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop item buy as non-host, ignroing; data:", data)
		return

	if not data.has("ITEM"):
		print("WARNING - received shop buy item without ITEM; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	if data.has("CHOICE"):
		emit_signal("client_shop_buy_item_choice", data["ITEM"], data.get("MECA", false), data["CHOICE"], player_index)
	else:
		emit_signal("client_shop_buy_item", data["ITEM"], player_index)


# Client -> host: dismantle a shop offer.
func shop_dismantle_item(item_string : String, is_meca : bool) -> void:
	send_p2p_packet({"ITEM": item_string, "MECA": is_meca}, MessageType.MESSAGE_TYPE_SHOP_DISMANTLE_ITEM, game_lobby_owner_id)


func _receive_shop_dismantle_item(data : Dictionary, sender_id : int) -> void:
	if not is_host() or not data.has("ITEM"):
		return
	var player_index : int = get_lobby_index_for_player(sender_id)
	if player_index >= 0:
		emit_signal("client_shop_dismantle_item", data["ITEM"], data.get("MECA", false), player_index)


# Client -> host: meca upgrade of an owned weapon (the finished weapon, by gear index).
func shop_meca_upgrade(weapon_index : int, upgraded_weapon_dict : Dictionary) -> void:
	send_p2p_packet({"WEAPON_INDEX": weapon_index, "UPGRADED": upgraded_weapon_dict}, MessageType.MESSAGE_TYPE_SHOP_MECA_UPGRADE, game_lobby_owner_id)


func _receive_shop_meca_upgrade(data : Dictionary, sender_id : int) -> void:
	if not is_host() or not data.has("WEAPON_INDEX") or not data.has("UPGRADED"):
		return
	var player_index : int = get_lobby_index_for_player(sender_id)
	if player_index >= 0:
		emit_signal("client_shop_meca_upgrade", data["WEAPON_INDEX"], data["UPGRADED"], player_index)


# Client -> host: reroll this player's shop.
func shop_reroll() -> void:
	send_p2p_packet({}, MessageType.MESSAGE_TYPE_SHOP_REROLL, game_lobby_owner_id)


func _receive_shop_reroll(sender_id : int) -> void:
	var player_index : int = get_lobby_index_for_player(sender_id)
	if not is_host():
		print("WARNING : client received reroll from client signal ", player_index)
		return

	emit_signal("client_shop_reroll", player_index)


# Client -> host: recycle an owned weapon.
func shop_weapon_discard(weapon_string : String) -> void:
	send_p2p_packet({"WEAPON": weapon_string}, MessageType.MESSAGE_TYPE_SHOP_WEAPON_DISCARD, game_lobby_owner_id)


func _receive_shop_weapon_discard(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop discard as non-host, ignroing; data:", data)
		return

	if not data.has("WEAPON"):
		print("WARNING - received shop discard without WEAPON; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	emit_signal("client_shop_discard_weapon", data["WEAPON"], player_index)


func shop_lock_item(item_string : String, wave_value : int) -> void:
	if is_host():
		request_shop_update()
	else:
		var data = {
			"ITEM": item_string,
			"WAVE_VALUE": wave_value,
		}

		send_p2p_packet(data, MessageType.MESSAGE_TYPE_SHOP_LOCK_ITEM, game_lobby_owner_id)


func _receive_shop_lock_item(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop lock as non-host, ignroing; data:", data)
		return

	if not data.has("ITEM") or not data.has("WAVE_VALUE"):
		print("WARNING - received shop item lock without item or wave_value; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	emit_signal("client_shop_lock_item", data["ITEM"], data["WAVE_VALUE"], player_index)


func shop_unlock_item(item_string : String) -> void:
	if is_host():
		request_shop_update()
	else:
		var data = {
			"ITEM": item_string,
		}

		send_p2p_packet(data, MessageType.MESSAGE_TYPE_SHOP_UNLOCK_ITEM, game_lobby_owner_id)


func _receive_shop_unlock_item(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop unlock as non-host, ignroing; data:", data)
		return

	if not data.has("ITEM"):
		print("WARNING - received shop item unlock without item; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	emit_signal("client_shop_unlock_item", data["ITEM"], player_index)


# Client -> host: combine an owned weapon with its pair.
func shop_combine_weapon(weapon_string : String, is_upgrade : bool) -> void:
	var data = {
		"WEAPON": weapon_string,
		"IS_UPGRADE": is_upgrade,
	}
	send_p2p_packet(data, MessageType.MESSAGE_TYPE_SHOP_COMBINE_WEAPON, game_lobby_owner_id)


func _receive_shop_combine_weapon(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		print("WARNING - received shop weapon combine as non-host, ignroing; data:", data)
		return

	if not data.has("WEAPON") or not data.has("IS_UPGRADE"):
		print("WARNING - received shop weapon combine without weapon or is_upgrade; data:", data)
		return

	var player_index : int = get_lobby_index_for_player(sender_id)
	emit_signal("client_shop_combine_weapon", data["WEAPON"], data["IS_UPGRADE"], player_index)


func send_round_start() -> void:
	send_p2p_packet({}, MessageType.MESSAGE_TYPE_HOST_ROUND_START)


func _receive_host_round_start() -> void:
	# Anything still queued from the PREVIOUS wave's tail is stale once a new round
	# begins -- only events arriving between now and the new Main's _ready matter.
	_pending_state_events.clear()
	_pending_state = null
	_pending_chunks.clear()
	_pending_sides.clear()
	# Shop-time stat overrides must never leak into combat: the client's own player
	# would read frozen shop values (speed, HP...) in its local simulation.
	Utils.remote_player_stats.clear()
	emit_signal("host_starts_round")


# Cursor moves travel alone, from each player straight to every other peer. They used to make
# the host rebroadcast the whole shop state (several kB, every panel rebuilt on every client) at
# each move of any cursor: hovering with a mouse flooded the clients until they froze and
# dropped (live, three players, 2026-12-20).
func send_shop_focus(focus_dict : Dictionary) -> void:
	send_p2p_packet(focus_dict, MessageType.MESSAGE_TYPE_SHOP_INVENTORY_ITEM_FOCUS)


func _receive_shop_focus(data : Dictionary, sender_id : int) -> void:
	var player_index := get_lobby_index_for_player(sender_id)
	if player_index >= 0 and player_index != get_my_index():
		emit_signal("shop_focus_received", data, player_index)


func get_my_index() -> int:
	return get_lobby_index_for_player(steam_id)


func leave_shop() -> void:
	send_p2p_packet({}, MessageType.MESSAGE_TYPE_LEAVE_SHOP)


func _receive_leave_shop() -> void:
	emit_signal("receive_leave_shop")


func send_game_state(state_dict : Dictionary) -> void:
	if is_host():
		# Positional snapshot -> CH_STATE (unreliable): a dropped/late packet is simply
		# superseded by the next one, so there is no reliable in-order head-of-line blocking.
		send_p2p_packet(state_dict, MessageType.MESSAGE_TYPE_MAIN_STATE)


# Dense waves: the snapshot's enemy rows ride separate unreliable chunks (see main.gd
# ENEMY_CHUNK_ROWS). Each chunk stands alone -- rows are absolute and deaths are reliable
# events -- so a lost chunk only delays those enemies by one tick.
func send_enemy_rows(chunk_dict : Dictionary) -> void:
	if is_host():
		send_p2p_packet(chunk_dict, MessageType.MESSAGE_TYPE_ENEMY_ROWS)


func send_side_state(side_dict : Dictionary) -> void:
	if is_host():
		send_p2p_packet(side_dict, MessageType.MESSAGE_TYPE_SIDE_STATE)


func send_fx_events(fx_dict : Dictionary) -> void:
	if is_host():
		send_p2p_packet(fx_dict, MessageType.MESSAGE_TYPE_FX_EVENTS)


func send_game_events(events_dict : Dictionary) -> void:
	if is_host():
		# One-shot deltas (deaths/spawns) -> CH_EVENTS (reliable) so none are ever lost.
		send_p2p_packet(events_dict, MessageType.MESSAGE_TYPE_MAIN_STATE_EVENTS)


# BTMISS backstop: the client asks the host to resend spawn statics for ids it has rows
# for but cannot instance. Reliable (CH_EVENTS); host answers via send_game_events.
func request_enemy_statics(ids : Array) -> void:
	if is_host():
		return
	send_p2p_packet({"IDS": ids}, MessageType.MESSAGE_TYPE_ENEMY_STATICS_REQUEST, game_lobby_owner_id)


func _receive_enemy_statics_request(data : Dictionary) -> void:
	if not is_host():
		return
	emit_signal("enemy_statics_requested", data.get("IDS", []))


func send_run_ended(won : bool, delay : float) -> void:
	if is_host():
		print("BTLOBBY " + bt_ts() + "sending RUN_ENDED won=%s delay=%.2f to %d members" % [str(won), delay, lobby_members.size() - 1])
		send_p2p_packet({"WON": won, "DELAY": delay}, MessageType.MESSAGE_TYPE_RUN_ENDED)


func _receive_run_ended(data : Dictionary) -> void:
	if is_host():
		return
	print("BTLOBBY " + bt_ts() + "received RUN_ENDED won=%s" % str(data.get("WON", false)))
	run_ended_by_host = true
	emit_signal("host_run_ended", data.get("WON", false), float(data.get("DELAY", 0.5)))



var superseded_snapshots : int = 0       # client: queued snapshots skipped for a newer one (diagnostics)
var _superseded_spawns := {}

func _stash_superseded_state(state_dict : Dictionary) -> void:
	superseded_snapshots += 1
	var spawns = state_dict.get("BATCHED_ENEMY_SPAWNS", {})
	for spawn_id in spawns:
		_superseded_spawns[spawn_id] = spawns[spawn_id]


func _merge_superseded_state(state_dict : Dictionary) -> void:
	if _superseded_spawns.empty():
		return
	var spawns = state_dict.get("BATCHED_ENEMY_SPAWNS", {})
	for spawn_id in _superseded_spawns:
		if not spawns.has(spawn_id):
			spawns[spawn_id] = _superseded_spawns[spawn_id]
	state_dict["BATCHED_ENEMY_SPAWNS"] = spawns
	_superseded_spawns.clear()


# Enemy-row chunks get the same newest-only rule as MAIN_STATE: after a stall, applying every
# queued chunk rebuilt 100+ enemies several times in one frame (1.6.6's T-Rex wave: client
# fps median ~21 against 1.6.2's ~46). Statics in the skipped chunks are carried forward.
func _emit_newest_enemy_chunks(batch : Array) -> void:
	# Newest copy PER CHUNK INDEX: keeping only the newest SEQ threw away chunk 2 and 3 of
	# the previous update whenever the next update's chunk 1 landed in the same pass, so
	# those enemies skipped a tick (the 1.6.7 hb sample with rows for 41 of 116).
	var newest = {}
	for chunk in batch:
		var idx = int(chunk.get("CHUNK", 0))
		if not newest.has(idx) or int(chunk.get("SEQ", 0)) > int(newest[idx].get("SEQ", 0)):
			newest[idx] = chunk
	var keep = newest.values()
	var carried = {}
	for chunk in batch:
		if not keep.has(chunk):
			superseded_snapshots += 1
			var spawns = chunk.get("BATCHED_ENEMY_SPAWNS", {})
			for spawn_id in spawns:
				carried[spawn_id] = spawns[spawn_id]
	var first = true
	for chunk in keep:
		if first and not carried.empty():
			var spawns = chunk.get("BATCHED_ENEMY_SPAWNS", {})
			for spawn_id in carried:
				if not spawns.has(spawn_id):
					spawns[spawn_id] = carried[spawn_id]
			chunk["BATCHED_ENEMY_SPAWNS"] = spawns
		first = false
		emit_signal("enemy_rows", chunk)


func _receive_game_state(state_dict : Dictionary) -> void:
	if is_host():
		print("ERR - HOST SHOULD NOT BE GETTING STATE UPDATES")
		return

	emit_signal("state_update", state_dict)


# One-shot reliable deltas (enemy spawn statics, deaths, effects). These are sent EXACTLY
# ONCE per fact (e.g. _enemy_statics_sent), but the client's Main scene takes ~1.1s to
# instantiate at every wave start (measured: the 62-71 snapshot backlog) and only connects
# "state_events" in its _ready. An emit with no listener silently discards the payload, so
# every enemy first seen by the host during that window stayed INVISIBLE on the client all
# wave (its rows are skipped for lack of statics), and deaths lost the same way could leave
# ghosts. Buffer undeliverable events here; the client Main drains them, in order, right
# after connecting (drain_pending_state_events).
var _pending_state_events := []

func _receive_game_events(events_dict : Dictionary) -> void:
	if is_host():
		return
	if get_signal_connection_list("state_events").empty():
		_pending_state_events.push_back(events_dict)
		return
	emit_signal("state_events", events_dict)


# Called by the client Main scene right after it connects "state_events": replay every
# events packet that arrived while no listener existed (wave-start scene load), oldest
# first, so one-shot spawn statics and deaths are never lost.
func drain_pending_state_events() -> void:
	if _pending_state_events.empty():
		return
	print("BTNET replaying %d buffered state_events packet(s) queued during scene load" % _pending_state_events.size())
	var queued = _pending_state_events
	_pending_state_events = []
	for events_dict in queued:
		emit_signal("state_events", events_dict)



# 1.6.6: UNRELIABLE + sequence-numbered, like the host's snapshot. Reliable at 60 Hz meant
# one late packet held every newer position behind it, so the host judged player 2's hits
# on a stale position (the ~0.3 s player-2 lag). The counter outlives Main scenes so a
# straggler from the previous wave can never pass for a newer one.
# Only the host consumes it: sent to the host alone, so a client never sees another
# client's position dict (which lacks the GOLD/XP keys the host's own snapshot carries).
var _client_pos_seq : int = 0
var _last_client_pos_seq := {}     # host: sender member id -> newest CSEQ applied

func send_client_position(client_position_dict : Dictionary) -> void:
	_client_pos_seq += 1
	client_position_dict["CSEQ"] = _client_pos_seq
	send_p2p_packet(client_position_dict, MessageType.MESSAGE_TYPE_CLIENT_POSITION, game_lobby_owner_id)


func _receive_client_position(data : Dictionary, sender_id : int) -> void:
	if not is_host():
		return
	var cseq = int(data.get("CSEQ", 0))
	if cseq > 0:
		# A rejoin restarts the client's counter at 1: anything far below the newest
		# seen is a fresh session, not a late packet.
		var last = int(_last_client_pos_seq.get(sender_id, 0))
		if cseq <= last and last - cseq < 120:
			return
		_last_client_pos_seq[sender_id] = cseq
	emit_signal("client_position", data, get_lobby_index_for_player(sender_id))


func send_client_menu_focus(client_menu_dict : Dictionary) -> void:
	send_p2p_packet(client_menu_dict, MessageType.MESSAGE_TYPE_CLIENT_FOCUS_MAIN_SCENE, game_lobby_owner_id)


func _receive_client_menu_focus(data : Dictionary, sender_id: int) -> void:
	if is_host():
		emit_signal("client_menu_focus", data, get_lobby_index_for_player(sender_id))


# Wave-end chooser presses go to the host only. A press broadcast to every peer was replayed by
# the other clients' containers as their own press, so one player's pick or take also picked
# or took for the others (seen live with three players, 2026-12-20).
# "weapon" is 1.2's combine / recycle / meca-upgrade of an owned weapon from a crate: data has
# ACTION ("combine" | "discard" | "meca"), WEAPON_INDEX into the player's RunData weapons (the
# host's order, from the last shop packet) and UPGRADED (meca only).
const CHOOSER_ACTION_TYPES := {
	"reroll": MessageType.MESSAGE_TYPE_MAIN_SCENE_REROLL_BUTTON_PRESSED,
	"choose": MessageType.MESSAGE_TYPE_MAIN_SCENE_CHOOSE_UPGRADE_PRESSED,
	"take": MessageType.MESSAGE_TYPE_MAIN_SCENE_TAKE_BUTTON_PRESSED,
	"discard": MessageType.MESSAGE_TYPE_MAIN_SCENE_DISCARD_BUTTON_PRESSED,
	"weapon": MessageType.MESSAGE_TYPE_MAIN_SCENE_WEAPON_ACTION,
}
const CHOOSER_ACTION_BY_TYPE := {
	MessageType.MESSAGE_TYPE_MAIN_SCENE_REROLL_BUTTON_PRESSED: "reroll",
	MessageType.MESSAGE_TYPE_MAIN_SCENE_CHOOSE_UPGRADE_PRESSED: "choose",
	MessageType.MESSAGE_TYPE_MAIN_SCENE_TAKE_BUTTON_PRESSED: "take",
	MessageType.MESSAGE_TYPE_MAIN_SCENE_DISCARD_BUTTON_PRESSED: "discard",
	MessageType.MESSAGE_TYPE_MAIN_SCENE_WEAPON_ACTION: "weapon",
}


# data carries STEP, the chooser step the client's screen showed (main.gd _bt_chooser_step).
func send_chooser_action(action : String, data : Dictionary) -> void:
	send_p2p_packet(data, CHOOSER_ACTION_TYPES[action], game_lobby_owner_id)


func _receive_chooser_action(action : String, data : Dictionary, sender_id : int) -> void:
	if is_host():
		emit_signal("client_chooser_action", action, data, get_lobby_index_for_player(sender_id))


func send_host_entered_shop() -> void:
	send_p2p_packet({}, MessageType.MESSAGE_TYPE_HOST_ENTERED_SHOP)


func _receive_host_entered_shop() -> void:
	emit_signal("host_entered_shop")


# --- Mid-run reconnect ---------------------------------------------------------------------
# A client that loses the relay link while a run is on keeps its scene and its seat: the relay
# holds the member 120 s and a HELLO carrying the old token reattaches it (rejoined = true).
# The host then readmits the seat and sends RESYNC, which rebuilds the client's run (RunData
# players, wave, and the main or shop scene -- _receive_resync). A host loss is never retried:
# the room is gone, so that still ends in the menu.

# Client: may this loss be recovered? (already trying counts: a failed attempt is a loss too)
func _can_auto_rejoin() -> bool:
	if _rejoining:
		return true
	return not is_host() and _roster_seated and _last_token != "" and _last_room != "" \
			and $"/root/BrotogetherOptions".in_multiplayer_game


func _start_rejoin() -> void:
	if _rejoining and not _rejoin_welcomed:
		return   # a failed attempt: the retry timer is already armed
	_rejoin_lost_ms = OS.get_ticks_msec()
	if not _rejoining:
		_rejoining = true
		_rejoin_attempts = 0
		print("BTREJOIN lost room=%s id=%d" % [_last_room, steam_id])
		_show_rejoin_overlay()
	else:
		print("BTREJOIN lost again before the host resumed us")
	_rejoin_welcomed = false
	_rejoin_timer.start(REJOIN_FIRST_DELAY_S)


# Client: seated in a run that is already on (back after a restart, or from the menu). Wait for
# the host's RESYNC behind the reconnect overlay, like a reconnect that reached the relay.
func _await_resume() -> void:
	_awaiting_roster = false
	_connect_timer.stop()
	_rejoining = true
	_rejoin_welcomed = true
	_rejoin_attempts = 0
	_rejoin_lost_ms = OS.get_ticks_msec()
	print("BTREJOIN joined a run in progress, waiting for the host")
	_show_rejoin_overlay()
	_update_rejoin_overlay("Reconnected - waiting for the host to resume your game...", 0)
	_rejoin_timer.start(REJOIN_INTERVAL_S)


# One step of the reconnect loop: every 2 s, a fresh HELLO with the old token, for up to 120 s.
func _rejoin_tick() -> void:
	if not _rejoining:
		return
	var now := OS.get_ticks_msec()
	var elapsed := now - _rejoin_lost_ms
	if elapsed > REJOIN_TOTAL_MS:
		print("BTREJOIN gave up after=%d attempts=%d" % [elapsed, _rejoin_attempts])
		_rejoin_give_up("Could not reconnect.")
		return
	_rejoin_timer.start(REJOIN_INTERVAL_S)
	if _rejoin_welcomed:
		_update_rejoin_overlay("Reconnected - waiting for the host to resume your game...", elapsed)
		return
	if relay.is_open() and now - _rejoin_attempt_ms < REJOIN_ATTEMPT_STALE_MS:
		return   # the previous attempt is still connecting
	_rejoin_attempts += 1
	_rejoin_attempt_ms = now
	_update_rejoin_overlay("Connection lost - reconnecting...", elapsed)
	var hello := {
		"room": _last_room,
		"name": _last_name,
		"role": "join",
		"compat": _local_compat(),
		"token": _last_token,
	}
	_connecting_room = _last_room
	var err : int = relay.connect_to_relay(_last_server, _last_port, hello)
	if err != OK:
		print("BTREJOIN attempt %d could not start: error %d" % [_rejoin_attempts, err])


func _on_rejoin_welcomed(my_id : int, host_id : int, token : String, rejoined : bool, _members : Array) -> void:
	if not rejoined or host_id != game_lobby_owner_id:
		# The hold ran out (or the room is a different one): we would be a stranger now.
		print("BTREJOIN refused rejoined=%s host_id=%d expected=%d" % [str(rejoined), host_id, game_lobby_owner_id])
		_rejoin_give_up("Could not reconnect: your seat was released.")
		return
	steam_id = my_id
	_last_token = token
	_rejoin_welcomed = true
	print("BTREJOIN ok after=%d" % (OS.get_ticks_msec() - _rejoin_lost_ms))
	_update_rejoin_overlay("Reconnected - waiting for the host to resume your game...", OS.get_ticks_msec() - _rejoin_lost_ms)


func _on_rejoin_rejected(reason : String, detail : String) -> void:
	print("BTREJOIN rejected: %s (%s)" % [reason, detail])
	match reason:
		"no_such_room":
			_rejoin_give_up("Could not reconnect: the host has left.")
		"proto_mismatch", "bad_room_code", "bad_hello":
			_rejoin_give_up(_reject_text(reason, detail))
		_:
			pass   # hello_timeout, server_full, ...: the retry timer tries again


func _rejoin_give_up(message : String) -> void:
	_return_to_menu(message)


func _finish_rejoin() -> void:
	_rejoining = false
	_rejoin_welcomed = false
	_rejoin_timer.stop()
	_hide_rejoin_overlay()


# Every way out of the lobby ends the reconnect machinery too (called from leave_game_lobby).
func _end_rejoin_state() -> void:
	_finish_rejoin()
	_pending_readmits.clear()
	_readmitted_ms.clear()
	_scene_mismatches.clear()
	_rescene_sent_ms.clear()
	_readmit_timer.stop()
	resync_state = {}


func _show_rejoin_overlay() -> void:
	_hide_rejoin_overlay()
	var layer := CanvasLayer.new()
	layer.layer = 128
	layer.pause_mode = Node.PAUSE_MODE_PROCESS
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.75)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.anchor_right = 1.0
	dim.anchor_bottom = 1.0
	layer.add_child(dim)
	var waiting = load("res://mods-unpacked/Pasha-Brotatogether/client/waiting.tscn").instance()
	waiting.position = Vector2(0, 360)
	layer.add_child(waiting)
	_rejoin_title = waiting.get_node("Label")
	_rejoin_detail = waiting.get_node("Message")
	_rejoin_title.align = Label.ALIGN_CENTER
	_rejoin_detail.align = Label.ALIGN_CENTER
	_rejoin_layer = layer
	add_child(layer)
	_update_rejoin_overlay("Connection lost - reconnecting...", 0)


func _update_rejoin_overlay(title : String, elapsed_ms : int) -> void:
	if _rejoin_title == null or not is_instance_valid(_rejoin_title):
		return
	_rejoin_title.text = title
	_rejoin_detail.text = "%d s / %d s" % [elapsed_ms / 1000, REJOIN_TOTAL_MS / 1000]


func _hide_rejoin_overlay() -> void:
	if _rejoin_layer != null and is_instance_valid(_rejoin_layer):
		_rejoin_layer.queue_free()
	_rejoin_layer = null
	_rejoin_title = null
	_rejoin_detail = null


# Client: the host readmitted us and describes where the run is. Rebuild the whole run from the
# host's (this game may have restarted since), then load the scene the host is in; its snapshots
# and the BTMISS statics requests refill the world. The new scene reads resync_state
# (take_resync_for).
func _receive_resync(data : Dictionary, sender_id : int) -> void:
	if is_host() or sender_id != game_lobby_owner_id:
		return
	var scene_kind := str(data.get("SCENE", ""))
	print("BTREJOIN resync scene=%s wave=%d" % [scene_kind, int(data.get("WAVE", -1))])
	if scene_kind != "main" and scene_kind != "shop":
		_return_to_menu(str(data.get("REASON", "The host is not in a wave or in the shop, so your game cannot be resumed.")))
		return
	if not _resume_run_from(data):
		_return_to_menu("Could not rebuild your game from the host's state.")
		return
	resync_state = data
	_finish_rejoin()
	_drop_queued_run_traffic()
	var path : String = MenuData.game_scene if scene_kind == "main" else RunData.get_shop_scene_path()
	var _error = get_tree().change_scene(path)


# The host's run in the game's own run-save format (JSON round-tripped exactly like a saved run),
# resumed the way the game continues a saved run, then this lobby's co-op players. False when the
# payload is unusable; RunData is then untouched.
func _resume_run_from(data : Dictionary) -> bool:
	var parsed = parse_json(str(data.get("RUN_STATE", "")))
	if not parsed is Dictionary or not bool(parsed.get("has_run_state", false)):
		return false
	var options = $"/root/BrotogetherOptions"
	_reset_run_data_in_room(false)
	RunData.resume_from_state(ProgressDataLoaderV3.new().deserialize_run_state(parsed))
	RunData.is_ban_mode_active = bool(data.get("BAN_MODE", false))
	options.in_multiplayer_game = true
	options.joining_multiplayer_lobby = false
	CoopService.clear_coop_players()
	CoopService.bt_add_network_players(lobby_members, steam_id)
	Utils.reset_stat_caches()
	RunData.reset_run_caches()
	return true

# RunData.reset() without leaving the room: the run_data.gd extension's reset() leaves it while
# in_multiplayer_game is set. The caller sets in_multiplayer_game for the next screen.
func _reset_run_data_in_room(restart : bool) -> void:
	$"/root/BrotogetherOptions".in_multiplayer_game = false
	RunData.reset(restart)


# Anything queued for the scene that is about to be replaced.
func _drop_queued_run_traffic() -> void:
	_pending_state = null
	_pending_chunks = []
	_pending_sides = {}
	_pending_state_events.clear()
	_superseded_spawns = {}
	Utils.remote_player_stats.clear()
	get_tree().paused = false


# Host, end-run screen "Restart": the same characters, weapons and danger again, in this room.
# Clients rebuild the fresh run from the host's own run state (the RESYNC format: a client never
# recorded the picks reset(true) replays), so every player starts identical. A seat emptied
# during the run cannot replay, so that goes back to the lobby instead.
func host_restart_run() -> void:
	if not is_host() or game_lobby_id <= 0:
		return
	if not left_players.empty():
		print("BTLOBBY " + bt_ts() + "restart with an empty seat: back to the lobby")
		host_back_to_lobby()
		return
	_reset_run_data_in_room(true)
	$"/root/BrotogetherOptions".in_multiplayer_game = true
	print("BTLOBBY " + bt_ts() + "sending RUN_RESTART to %d members" % (lobby_members.size() - 1))
	send_p2p_packet(_build_resync({}), MessageType.MESSAGE_TYPE_RUN_RESTART)
	_start_restarted_run()


func _receive_run_restart(data : Dictionary, sender_id : int) -> void:
	if is_host() or sender_id != game_lobby_owner_id:
		return
	print("BTLOBBY " + bt_ts() + "received RUN_RESTART")
	run_ended_by_host = false
	if not _resume_run_from(data):
		_return_to_menu("Could not rebuild your game from the host's state.")
		return
	_drop_queued_run_traffic()
	_start_restarted_run()


# Vanilla's Restart tail (base_end_run.gd _on_RestartButton_pressed).
func _start_restarted_run() -> void:
	MusicManager.play(0)
	ProgressData.increment_stat("run_started")
	var _error = get_tree().change_scene(MenuData.game_scene)
	ProgressData.start_activity()


# Host, end-run screen "New run" (and Restart with an empty seat): everyone goes back to this
# room's character selection. Seats emptied during the run are dropped and the room takes
# newcomers again until the next run is set up.
func host_back_to_lobby() -> void:
	if not is_host() or game_lobby_id <= 0:
		return
	var open_before := _roster_open_slot_count()
	var removed := 0
	var left : Array = left_players.keys()
	left.sort()
	left.invert()
	for idx in left:
		if idx > 0 and idx < lobby_members.size():
			lobby_members.remove(idx)
			lobby_member_names.remove(idx)
			removed += 1
	left_players.clear()
	_pending_readmits.clear()
	_readmit_timer.stop()
	_readmitted_ms.clear()
	_scene_mismatches.clear()
	_normalize_locks(open_before + removed)
	_lobby_open = true
	_publish_roster()   # before BACK_TO_LOBBY: same reliable channel, so clients seat from it
	print("BTLOBBY " + bt_ts() + "sending BACK_TO_LOBBY to %d members" % (lobby_members.size() - 1))
	send_p2p_packet({}, MessageType.MESSAGE_TYPE_BACK_TO_LOBBY)
	_back_to_lobby_local()


func _receive_back_to_lobby(sender_id : int) -> void:
	if is_host() or sender_id != game_lobby_owner_id:
		return
	print("BTLOBBY " + bt_ts() + "received BACK_TO_LOBBY")
	_back_to_lobby_local()


# Vanilla's New run (base_end_run.gd _on_NewRunButton_pressed), minus leaving the room.
# in_multiplayer_game stays false: the lobby screens are not a run yet.
func _back_to_lobby_local() -> void:
	run_ended_by_host = false
	_reset_run_data_in_room(false)
	MusicManager.tween(-5)
	_enter_lobby_scene()
	ProgressData.start_activity()



# The scene that just loaded after a RESYNC asks for it once: returns it (and forgets it) when
# it is for `kind` ("main" or "shop"), else {}.
func take_resync_for(kind : String) -> Dictionary:
	if str(resync_state.get("SCENE", "")) != kind:
		return {}
	var taken := resync_state
	resync_state = {}
	return taken


# Host: a seated member came back while the run is on (its relay token reattached it, or it
# rejoined under the name of a seat that left). It is readmitted as soon as the host is in a scene
# that can take it; until then its seat stays marked as left (so the wave-end chooser keeps
# auto-resolving it). The roster goes out now: it tells the member it is seated in a run, so it
# waits for its RESYNC instead of timing out.
func _host_queue_readmit(member_id : int, member_name : String) -> void:
	var idx := get_lobby_index_for_player(member_id)
	if idx <= 0:
		return
	_pending_readmits[idx] = {"id": member_id, "name": member_name, "since": OS.get_ticks_msec()}
	_publish_roster()
	_flush_readmits()
	if not _pending_readmits.empty() and _readmit_timer.is_stopped():
		_readmit_timer.start()


func _flush_readmits() -> void:
	var scene = get_tree().current_scene
	var info := {}
	if scene != null and scene.has_method("bt_resync_info"):
		info = scene.bt_resync_info()
	var kind := str(info.get("SCENE", ""))
	var now := OS.get_ticks_msec()
	for idx in _pending_readmits.keys():
		var entry : Dictionary = _pending_readmits[idx]
		if idx >= lobby_members.size() or lobby_members[idx] != entry["id"]:
			_pending_readmits.erase(idx)
			continue
		if kind == "":
			if now - int(entry["since"]) > READMIT_GIVE_UP_MS:
				_pending_readmits.erase(idx)
				send_p2p_packet({"SCENE": "", "REASON": "The host is not in a wave or in the shop, so your game cannot be resumed."}, MessageType.MESSAGE_TYPE_RESYNC, int(entry["id"]))
			continue
		if kind == "main" and bool(info.get("WAVE_OVER", false)):
			continue   # the wave-end chooser: wait for the shop
		_pending_readmits.erase(idx)
		_host_readmit(idx, str(entry["name"]), info)
	if _pending_readmits.empty():
		_readmit_timer.stop()


func _host_readmit(idx : int, member_name : String, info : Dictionary) -> void:
	left_players.erase(idx)
	_readmitted_ms[idx] = OS.get_ticks_msec()
	_scene_mismatches[idx] = 0
	var scene = get_tree().current_scene
	if scene != null and scene.has_method("bt_on_readmit"):
		scene.bt_on_readmit(idx)
	print("BTREJOIN readmit idx=%d" % idx)
	print("BTLOBBY " + bt_ts() + "%s is back in slot %d (scene=%s)" % [member_name, idx, str(info.get("SCENE", ""))])
	_publish_roster()
	send_p2p_packet(_build_resync(info), MessageType.MESSAGE_TYPE_RESYNC, lobby_members[idx])
	print("BTREJOIN resync sent idx=%d bytes=%d" % [idx, last_packet_bytes])


func _build_resync(info : Dictionary) -> Dictionary:
	var result := {
		"WAVE": RunData.current_wave,
		"RUN_STATE": to_json(ProgressDataLoaderV3.new().serialize_run_state(ProgressData.get_run_state())),
		"BAN_MODE": RunData.is_ban_mode_active,
	}
	for key in info:
		result[key] = info[key]
	return result


# Host: a freshly readmitted client can end up in the wrong scene: the host moved between the
# main scene and the shop while the client was still loading its RESYNC scene, and one-shot
# HOST_ENTERED_SHOP / LEAVE_SHOP had no listener yet. Its 1 Hz status names its scene, so for 30 s
# after a readmit, RESCENE_MISMATCHES consecutive statuses that differ from ours re-send RESYNC for
# the scene we are in now (at most once per 5 s per player).
func _check_rescene(idx : int, client_scene : String) -> void:
	if not _readmitted_ms.has(idx) or client_scene == "":
		return
	var now := OS.get_ticks_msec()
	if now - int(_readmitted_ms[idx]) > RESCENE_WATCH_MS:
		_readmitted_ms.erase(idx)
		_scene_mismatches.erase(idx)
		return
	var scene = get_tree().current_scene
	if scene == null or not scene.has_method("bt_resync_info") or left_players.has(idx) or _pending_readmits.has(idx):
		return
	if scene.name == client_scene:
		_scene_mismatches[idx] = 0
		return
	_scene_mismatches[idx] = int(_scene_mismatches.get(idx, 0)) + 1
	if _scene_mismatches[idx] < RESCENE_MISMATCHES:
		return
	if now - int(_rescene_sent_ms.get(idx, -RESCENE_MIN_INTERVAL_MS)) < RESCENE_MIN_INTERVAL_MS:
		return
	var info : Dictionary = scene.bt_resync_info()
	if str(info.get("SCENE", "")) == "" or idx >= lobby_members.size():
		return
	_rescene_sent_ms[idx] = now
	_scene_mismatches[idx] = 0
	print("BTREJOIN rescene idx=%d scene=%s" % [idx, str(info["SCENE"])])
	send_p2p_packet(_build_resync(info), MessageType.MESSAGE_TYPE_RESYNC, lobby_members[idx])
