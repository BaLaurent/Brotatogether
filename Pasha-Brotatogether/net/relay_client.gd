extends Reference

# UDP relay client. The only mod code that touches ENet.
# Wire protocol: see relay/relay_main.gd (the server) and the constants below.

# Client -> relay
const OP_HELLO := 0x01
const OP_SEND := 0x02
const OP_PING := 0x03
const OP_BYE := 0x04
# Relay -> client
const OP_WELCOME := 0x10
const OP_REJECT := 0x11
const OP_MEMBER_JOINED := 0x12
const OP_MEMBER_LEFT := 0x13
const OP_DATA := 0x14
const OP_PONG := 0x15
const OP_ROOM_CLOSED := 0x16

# Logical channels. Each maps to an ENet transfer mode and channel.
const CH_CONTROL := 0
const CH_EVENTS := 1
const CH_STATE := 2

const PROTO := 1
const DEFAULT_PORT := 27700
const ENET_CHANNEL_COUNT := 4
const RELIABLE_CHANNEL_CONTROL := 1
const RELIABLE_CHANNEL_EVENTS := 3
const UNRELIABLE_CHANNEL_STATE := 2

const PING_INTERVAL_MS := 1000
const SILENCE_TIMEOUT_MS := 8000
const RTT_ALPHA := 0.2
const BYE_FLUSH_MS := 30

signal welcomed(my_id, host_id, token, rejoined, members, host_compat)
signal rejected(reason, detail)
signal member_joined(member_id, member_name, rejoined)
signal member_left(member_id)
signal room_closed(reason)
signal data_received(sender_id, channel, payload)
signal connection_lost()
signal rtt_updated(rtt_ms)

var my_id := -1
var host_id := -1
var token := ""
var rtt_ms := 0.0

var _peer: NetworkedMultiplayerENet = null
var _connected := false
var _hello := {}
var _last_ping_ms := 0
var _last_recv_ms := 0
var _has_rtt := false
# Set by ENet signal handlers; acted on after poll() returns, because the
# connection must not be torn down from inside NetworkedMultiplayerENet.poll().
var _hello_due := false
var _lost_due := false


# Sets the ENet transfer mode and channel for a logical channel on `peer`.
static func configure_peer(peer: NetworkedMultiplayerENet, channel: int) -> void:
	match channel:
		CH_STATE:
			peer.transfer_mode = NetworkedMultiplayerPeer.TRANSFER_MODE_UNRELIABLE
			peer.transfer_channel = UNRELIABLE_CHANNEL_STATE
		CH_EVENTS:
			peer.transfer_mode = NetworkedMultiplayerPeer.TRANSFER_MODE_RELIABLE
			peer.transfer_channel = RELIABLE_CHANNEL_EVENTS
		_:
			peer.transfer_mode = NetworkedMultiplayerPeer.TRANSFER_MODE_RELIABLE
			peer.transfer_channel = RELIABLE_CHANNEL_CONTROL


static func read_u32(bytes: PoolByteArray, offset: int) -> int:
	return bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24)


static func u32_bytes(value: int) -> PoolByteArray:
	return PoolByteArray([value & 0xFF, (value >> 8) & 0xFF, (value >> 16) & 0xFF, (value >> 24) & 0xFF])


# Bytes from `offset` to the end, empty when there is nothing there.
static func tail(bytes: PoolByteArray, offset: int) -> PoolByteArray:
	if bytes.size() <= offset:
		return PoolByteArray()
	return bytes.subarray(offset, bytes.size() - 1)


# Op byte followed by a JSON body.
static func json_packet(op: int, body: Dictionary) -> PoolByteArray:
	var packet := PoolByteArray([op])
	packet.append_array(to_json(body).to_utf8())
	return packet


# Parses the JSON body after the op byte; an empty Dictionary when it is not one.
static func parse_json_body(packet: PoolByteArray) -> Dictionary:
	var parsed = parse_json(tail(packet, 1).get_string_from_utf8())
	if parsed is Dictionary:
		return parsed
	return {}


func connect_to_relay(host: String, port: int, hello: Dictionary) -> int:
	close(false)
	_hello = hello.duplicate()
	if not _hello.has("proto"):
		_hello["proto"] = PROTO
	my_id = -1
	host_id = -1
	token = ""
	rtt_ms = 0.0
	_has_rtt = false
	_connected = false
	_hello_due = false
	_lost_due = false

	var peer := NetworkedMultiplayerENet.new()
	peer.channel_count = ENET_CHANNEL_COUNT
	peer.server_relay = false
	var err: int = peer.create_client(host, port)
	if err != OK:
		return err
	peer.connect("connection_succeeded", self, "_on_connection_succeeded")
	peer.connect("connection_failed", self, "_on_connection_failed")
	peer.connect("server_disconnected", self, "_on_server_disconnected")
	_peer = peer
	_last_recv_ms = OS.get_ticks_msec()
	return OK


func send(dest_id: int, channel: int, payload: PoolByteArray) -> void:
	if not _connected:
		return
	var packet := PoolByteArray([OP_SEND, channel])
	packet.append_array(u32_bytes(dest_id))
	packet.append_array(payload)
	_put(channel, packet)


func poll() -> void:
	if _peer == null:
		return
	_peer.poll()
	if _lost_due:
		_lose()
		return
	if _hello_due:
		_hello_due = false
		_put(CH_CONTROL, json_packet(OP_HELLO, _hello))
	while _peer != null and _peer.get_available_packet_count() > 0:
		_handle_packet(_peer.get_packet())
	if _peer == null or not _connected:
		return
	var now := OS.get_ticks_msec()
	if now - _last_recv_ms > SILENCE_TIMEOUT_MS:
		_lose()
		return
	if now - _last_ping_ms >= PING_INTERVAL_MS:
		_last_ping_ms = now
		var packet := PoolByteArray([OP_PING])
		packet.append_array(u32_bytes(now))
		_put(CH_STATE, packet)


func close(send_bye: bool = true) -> void:
	if _peer == null:
		return
	if send_bye and _connected:
		_put(CH_CONTROL, PoolByteArray([OP_BYE]))
		# Give ENet a moment to flush the BYE before the disconnect drops queued packets.
		var deadline := OS.get_ticks_msec() + BYE_FLUSH_MS
		while OS.get_ticks_msec() < deadline:
			_peer.poll()
			OS.delay_msec(2)
	_shutdown()


func is_open() -> bool:
	return _peer != null


func _put(channel: int, packet: PoolByteArray) -> void:
	_peer.set_target_peer(NetworkedMultiplayerPeer.TARGET_PEER_SERVER)
	configure_peer(_peer, channel)
	_peer.put_packet(packet)


func _shutdown() -> void:
	var peer := _peer
	_peer = null
	_connected = false
	_hello_due = false
	_lost_due = false
	if peer != null:
		peer.close_connection()


# Closes the connection without BYE, then reports it.
func _lose() -> void:
	_shutdown()
	emit_signal("connection_lost")


func _on_connection_succeeded() -> void:
	_connected = true
	_last_recv_ms = OS.get_ticks_msec()
	_last_ping_ms = _last_recv_ms - PING_INTERVAL_MS
	_hello_due = true


func _on_connection_failed() -> void:
	_lost_due = true


func _on_server_disconnected() -> void:
	_lost_due = true


func _handle_packet(packet: PoolByteArray) -> void:
	if packet.size() == 0:
		return
	_last_recv_ms = OS.get_ticks_msec()
	match packet[0]:
		OP_WELCOME:
			var body := parse_json_body(packet)
			my_id = int(body.get("member_id", -1))
			host_id = int(body.get("host_id", -1))
			token = str(body.get("token", ""))
			var members := []
			for entry in body.get("members", []):
				members.append({"id": int(entry.get("id", -1)), "name": str(entry.get("name", ""))})
			var host_compat = body.get("host_compat", {})
			if not host_compat is Dictionary:
				host_compat = {}
			emit_signal("welcomed", my_id, host_id, token, bool(body.get("rejoined", false)), members, host_compat)
		OP_REJECT:
			var body := parse_json_body(packet)
			_shutdown()
			emit_signal("rejected", str(body.get("reason", "")), str(body.get("detail", "")))
		OP_MEMBER_JOINED:
			var body := parse_json_body(packet)
			emit_signal("member_joined", int(body.get("id", -1)), str(body.get("name", "")), bool(body.get("rejoined", false)))
		OP_MEMBER_LEFT:
			var body := parse_json_body(packet)
			emit_signal("member_left", int(body.get("id", -1)))
		OP_DATA:
			if packet.size() >= 6:
				emit_signal("data_received", read_u32(packet, 2), packet[1], tail(packet, 6))
		OP_PONG:
			if packet.size() >= 5:
				_on_pong(read_u32(packet, 1))
		OP_ROOM_CLOSED:
			var body := parse_json_body(packet)
			_shutdown()
			emit_signal("room_closed", str(body.get("reason", "")))


func _on_pong(nonce: int) -> void:
	var sample := float((OS.get_ticks_msec() - nonce) & 0xFFFFFFFF)
	if sample > 60000.0:
		return
	if _has_rtt:
		rtt_ms = rtt_ms + RTT_ALPHA * (sample - rtt_ms)
	else:
		rtt_ms = sample
		_has_rtt = true
	emit_signal("rtt_updated", rtt_ms)
