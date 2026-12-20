extends SceneTree

# Brotatogether relay: forwards opaque payloads between the members of a room.
# Run: godot_server --path relay -s res://relay_main.gd   (port from env RELAY_PORT)

const RelayClientScript = preload("res://net/relay_client.gd")

const MAX_ROOMS := 32
const MAX_CONNECTED_MEMBERS := 4
const MAX_PEERS := 64
const MAX_PAYLOAD_BYTES := 65536
const MAX_NAME_LENGTH := 24
const HELLO_TIMEOUT_MS := 5000
const DISCONNECT_DELAY_MS := 500
const HOLD_MS := 120000
const STATS_INTERVAL_MS := 60000
const FIRST_MEMBER_ID := 1000

# rooms[code] = {host_id, host_compat, members: {id: {peer, name, token, connected, left_ms}}}
var rooms := {}
var peer_to_member := {}  # peer id -> {room, id}
var member_room := {}  # member id -> room code
var connected_peers := {}  # peer id -> true
var hello_deadlines := {}  # peer id -> ms
var disconnect_at := {}  # peer id -> ms

var _enet: NetworkedMultiplayerENet
var _room_regex := RegEx.new()
var _next_member_id := FIRST_MEMBER_ID
var _next_stats_ms := 0
var _pkts_in := 0
var _pkts_out := 0
var _bytes_out := 0


func _initialize() -> void:
	Engine.target_fps = 250
	_room_regex.compile("^[A-Z0-9]{4,12}$")
	var port := int(OS.get_environment("RELAY_PORT")) if OS.get_environment("RELAY_PORT") != "" else RelayClientScript.DEFAULT_PORT
	_enet = NetworkedMultiplayerENet.new()
	_enet.channel_count = RelayClientScript.ENET_CHANNEL_COUNT
	_enet.server_relay = false
	var err: int = _enet.create_server(port, MAX_PEERS)
	if err != OK:
		_log("ERROR create_server port=%d err=%d" % [port, err])
		quit(1)
		return
	_enet.connect("peer_connected", self, "_on_peer_connected")
	_enet.connect("peer_disconnected", self, "_on_peer_disconnected")
	_next_stats_ms = OS.get_ticks_msec() + STATS_INTERVAL_MS
	_log("LISTEN port=%d" % port)


func _idle(_delta: float) -> bool:
	_enet.poll()
	while _enet.get_available_packet_count() > 0:
		# get_packet_peer() reports the head of the queue, so it must run before get_packet().
		var peer_id: int = _enet.get_packet_peer()
		var packet: PoolByteArray = _enet.get_packet()
		_pkts_in += 1
		_handle_packet(peer_id, packet)
	_expire(OS.get_ticks_msec())
	return false


func _log(message: String) -> void:
	var t := OS.get_datetime(true)
	print("%04d-%02d-%02dT%02d:%02d:%02dZ %s" % [t.year, t.month, t.day, t.hour, t.minute, t.second, message])


# ---------------------------------------------------------------- transport

func _send_to_peer(peer_id: int, channel: int, packet: PoolByteArray) -> void:
	if not connected_peers.has(peer_id):
		return
	_enet.set_target_peer(peer_id)
	RelayClientScript.configure_peer(_enet, channel)
	_enet.put_packet(packet)
	_pkts_out += 1
	_bytes_out += packet.size()


func _send_json(peer_id: int, op: int, body: Dictionary) -> void:
	_send_to_peer(peer_id, RelayClientScript.CH_CONTROL, RelayClientScript.json_packet(op, body))


func _send_to_members(room: Dictionary, except_id: int, op: int, body: Dictionary) -> void:
	var packet := RelayClientScript.json_packet(op, body)
	for id in room.members:
		var member: Dictionary = room.members[id]
		if id != except_id and member.connected:
			_send_to_peer(member.peer, RelayClientScript.CH_CONTROL, packet)


func _reject(peer_id: int, reason: String, detail: String) -> void:
	_log("REJECT peer=%d reason=%s" % [peer_id, reason])
	_send_json(peer_id, RelayClientScript.OP_REJECT, {"reason": reason, "detail": detail})
	hello_deadlines.erase(peer_id)
	disconnect_at[peer_id] = OS.get_ticks_msec() + DISCONNECT_DELAY_MS


func _on_peer_connected(peer_id: int) -> void:
	_log("CONNECT peer=%d" % peer_id)
	connected_peers[peer_id] = true
	hello_deadlines[peer_id] = OS.get_ticks_msec() + HELLO_TIMEOUT_MS


func _on_peer_disconnected(peer_id: int) -> void:
	connected_peers.erase(peer_id)
	hello_deadlines.erase(peer_id)
	disconnect_at.erase(peer_id)
	_member_gone(peer_id, true)


# ---------------------------------------------------------------- packets

func _handle_packet(peer_id: int, packet: PoolByteArray) -> void:
	if packet.size() == 0 or disconnect_at.has(peer_id):
		return
	match packet[0]:
		RelayClientScript.OP_HELLO:
			if not peer_to_member.has(peer_id):
				_handle_hello(peer_id, packet)
		RelayClientScript.OP_SEND:
			if peer_to_member.has(peer_id):
				_handle_send(peer_id, packet)
		RelayClientScript.OP_PING:
			if packet.size() >= 5:
				var pong := PoolByteArray([RelayClientScript.OP_PONG])
				pong.append_array(RelayClientScript.tail(packet, 1).subarray(0, 3))
				_send_to_peer(peer_id, RelayClientScript.CH_STATE, pong)
		RelayClientScript.OP_BYE:
			_member_gone(peer_id, false)
			disconnect_at[peer_id] = OS.get_ticks_msec() + DISCONNECT_DELAY_MS


func _handle_hello(peer_id: int, packet: PoolByteArray) -> void:
	var hello := RelayClientScript.parse_json_body(packet)
	var role := str(hello.get("role", ""))
	var code := str(hello.get("room", "")).strip_edges().to_upper()
	_log("HELLO peer=%d room=%s role=%s name=%s" % [peer_id, code, role, str(hello.get("name", ""))])
	if hello.empty() or not (role == "host" or role == "join") or not hello.has("proto"):
		_reject(peer_id, "bad_hello", "Malformed hello.")
		return
	if int(hello.proto) != RelayClientScript.PROTO:
		_reject(peer_id, "proto_mismatch", "Relay speaks protocol %d, client %s." % [RelayClientScript.PROTO, str(hello.proto)])
		return
	if not _room_regex.search(code):
		_reject(peer_id, "bad_room_code", "Room codes are 4-12 letters or digits.")
		return
	var member_name := str(hello.get("name", "")).strip_edges().left(MAX_NAME_LENGTH)
	if member_name == "":
		member_name = "Player"
	if role == "host":
		_host_room(peer_id, code, member_name, hello)
	else:
		_join_room(peer_id, code, member_name, str(hello.get("token", "")))


func _host_room(peer_id: int, code: String, member_name: String, hello: Dictionary) -> void:
	if rooms.has(code):
		_reject(peer_id, "room_taken", "That room code is already in use.")
		return
	if rooms.size() >= MAX_ROOMS:
		_reject(peer_id, "server_full", "The relay has no free rooms.")
		return
	var compat = hello.get("compat", {})
	var member_id := _allocate_member(peer_id, code)
	rooms[code] = {
		"host_id": member_id,
		"host_compat": compat if compat is Dictionary else {},
		"members": {member_id: _new_member(peer_id, member_name)},
	}
	_welcome(peer_id, code, member_id, false)


func _join_room(peer_id: int, code: String, member_name: String, token: String) -> void:
	if not rooms.has(code):
		_reject(peer_id, "no_such_room", "No room with that code.")
		return
	var room: Dictionary = rooms[code]
	if token != "":
		for id in room.members:
			var held: Dictionary = room.members[id]
			if id != room.host_id and held.token == token:
				_reattach(peer_id, code, id, held, member_name)
				return
	var connected := 0
	for id in room.members:
		if room.members[id].connected:
			connected += 1
	if connected >= MAX_CONNECTED_MEMBERS:
		_reject(peer_id, "room_full", "The room is full.")
		return
	var member_id := _allocate_member(peer_id, code)
	room.members[member_id] = _new_member(peer_id, member_name)
	_welcome(peer_id, code, member_id, false)


func _reattach(peer_id: int, code: String, member_id: int, member: Dictionary, member_name: String) -> void:
	if member.connected:
		# The old connection is stale; drop it without triggering a leave.
		peer_to_member.erase(member.peer)
		disconnect_at[member.peer] = OS.get_ticks_msec() + DISCONNECT_DELAY_MS
	member.peer = peer_id
	member.name = member_name
	member.connected = true
	member.left_ms = 0
	peer_to_member[peer_id] = {"room": code, "id": member_id}
	_welcome(peer_id, code, member_id, true)


func _new_member(peer_id: int, member_name: String) -> Dictionary:
	return {
		"peer": peer_id,
		"name": member_name,
		"token": Crypto.new().generate_random_bytes(8).hex_encode(),
		"connected": true,
		"left_ms": 0,
	}


func _allocate_member(peer_id: int, code: String) -> int:
	var member_id := _next_member_id
	_next_member_id += 1
	peer_to_member[peer_id] = {"room": code, "id": member_id}
	member_room[member_id] = code
	return member_id


func _welcome(peer_id: int, code: String, member_id: int, rejoined: bool) -> void:
	hello_deadlines.erase(peer_id)
	var room: Dictionary = rooms[code]
	var member: Dictionary = room.members[member_id]
	var members := []
	for id in room.members:
		if room.members[id].connected:
			members.append({"id": id, "name": room.members[id].name})
	_log("JOIN room=%s id=%d name=%s rejoined=%s" % [code, member_id, member.name, str(rejoined).to_lower()])
	_send_json(peer_id, RelayClientScript.OP_WELCOME, {
		"member_id": member_id,
		"host_id": room.host_id,
		"token": member.token,
		"rejoined": rejoined,
		"members": members,
		"host_compat": room.host_compat,
	})
	_send_to_members(room, member_id, RelayClientScript.OP_MEMBER_JOINED, {"id": member_id, "name": member.name, "rejoined": rejoined})


func _handle_send(peer_id: int, packet: PoolByteArray) -> void:
	if packet.size() < 6 or packet.size() - 6 > MAX_PAYLOAD_BYTES:
		return
	var channel: int = packet[1]
	if channel > RelayClientScript.CH_STATE:
		return
	var info: Dictionary = peer_to_member[peer_id]
	var room: Dictionary = rooms[info.room]
	var dest := RelayClientScript.read_u32(packet, 2)
	var out := PoolByteArray([RelayClientScript.OP_DATA, channel])
	out.append_array(RelayClientScript.u32_bytes(info.id))
	out.append_array(RelayClientScript.tail(packet, 6))
	if dest == 0:
		for id in room.members:
			var member: Dictionary = room.members[id]
			if id != info.id and member.connected:
				_send_to_peer(member.peer, channel, out)
	elif dest != info.id and room.members.has(dest) and room.members[dest].connected:
		_send_to_peer(room.members[dest].peer, channel, out)


# ---------------------------------------------------------------- leaving

# A member's connection ended. `hold` keeps a non-host member for token rejoin.
func _member_gone(peer_id: int, hold: bool) -> void:
	if not peer_to_member.has(peer_id):
		return
	var info: Dictionary = peer_to_member[peer_id]
	peer_to_member.erase(peer_id)
	var room: Dictionary = rooms[info.room]
	if info.id == room.host_id:
		_close_room(info.room, "host_left")
		return
	var member: Dictionary = room.members[info.id]
	_log("LEAVE room=%s id=%d held=%s" % [info.room, info.id, str(hold).to_lower()])
	if hold:
		member.connected = false
		member.left_ms = OS.get_ticks_msec()
	else:
		room.members.erase(info.id)
		member_room.erase(info.id)
	_send_to_members(room, info.id, RelayClientScript.OP_MEMBER_LEFT, {"id": info.id})


func _close_room(code: String, reason: String) -> void:
	_log("CLOSE room=%s reason=%s" % [code, reason])
	var room: Dictionary = rooms[code]
	_send_to_members(room, -1, RelayClientScript.OP_ROOM_CLOSED, {"reason": reason})
	var due := OS.get_ticks_msec() + DISCONNECT_DELAY_MS
	for id in room.members:
		var member: Dictionary = room.members[id]
		peer_to_member.erase(member.peer)
		member_room.erase(id)
		if member.connected:
			disconnect_at[member.peer] = due
	rooms.erase(code)


func _expire(now: int) -> void:
	for peer_id in disconnect_at.keys():
		if disconnect_at[peer_id] <= now:
			disconnect_at.erase(peer_id)
			if connected_peers.has(peer_id):
				_enet.disconnect_peer(peer_id)
	for peer_id in hello_deadlines.keys():
		if hello_deadlines[peer_id] <= now:
			_reject(peer_id, "hello_timeout", "No hello received.")
	for code in rooms:
		var room: Dictionary = rooms[code]
		for id in room.members.keys():
			var member: Dictionary = room.members[id]
			if not member.connected and now - member.left_ms >= HOLD_MS:
				_log("EXPIRE room=%s id=%d" % [code, id])
				room.members.erase(id)
				member_room.erase(id)
	if now >= _next_stats_ms:
		_next_stats_ms = now + STATS_INTERVAL_MS
		var members := 0
		for code in rooms:
			for id in rooms[code].members:
				if rooms[code].members[id].connected:
					members += 1
		_log("STATS rooms=%d members=%d pkts_in=%d pkts_out=%d bytes_out=%d" % [rooms.size(), members, _pkts_in, _pkts_out, _bytes_out])
