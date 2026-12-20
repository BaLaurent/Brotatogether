extends SceneTree

# Protocol tests against a running relay on $RELAY_HOST:$RELAY_PORT (default 127.0.0.1, see
# tools/test_relay.sh). Room codes are fixed, so run it against an otherwise idle relay.

const RelayClientScript = preload("res://net/relay_client.gd")

const SCENARIO_TIMEOUT_MS := 5000
const QUIET_MS := 250

var _port := 27700
var _host := "127.0.0.1"
var _recs := []
var _failed := 0


# Records every signal of one RelayClient as {n: name, ...} events.
class Rec:
	extends Reference

	var client
	var events := []

	func _init(c) -> void:
		client = c
		c.connect("welcomed", self, "_on_welcomed")
		c.connect("rejected", self, "_on_rejected")
		c.connect("member_joined", self, "_on_member_joined")
		c.connect("member_left", self, "_on_member_left")
		c.connect("room_closed", self, "_on_room_closed")
		c.connect("data_received", self, "_on_data")
		c.connect("connection_lost", self, "_on_lost")
		c.connect("rtt_updated", self, "_on_rtt")

	func _on_welcomed(my_id, host_id, token, rejoined, members, host_compat) -> void:
		events.append({"n": "welcomed", "my_id": my_id, "host_id": host_id, "token": token, "rejoined": rejoined, "members": members, "host_compat": host_compat})

	func _on_rejected(reason, detail) -> void:
		events.append({"n": "rejected", "reason": reason, "detail": detail})

	func _on_member_joined(id, member_name, rejoined) -> void:
		events.append({"n": "member_joined", "id": id, "name": member_name, "rejoined": rejoined})

	func _on_member_left(id) -> void:
		events.append({"n": "member_left", "id": id})

	func _on_room_closed(reason) -> void:
		events.append({"n": "room_closed", "reason": reason})

	func _on_data(sender_id, channel, payload) -> void:
		events.append({"n": "data", "src": sender_id, "channel": channel, "payload": payload})

	func _on_lost() -> void:
		events.append({"n": "connection_lost"})

	func _on_rtt(rtt) -> void:
		events.append({"n": "rtt", "rtt": rtt})

	func count(event_name: String) -> int:
		var total := 0
		for e in events:
			if e.n == event_name:
				total += 1
		return total

	# Removes and returns the first event with this name, or null.
	func take(event_name: String):
		for i in events.size():
			if events[i].n == event_name:
				var e = events[i]
				events.remove(i)
				return e
		return null


func _initialize() -> void:
	var env := OS.get_environment("RELAY_PORT")
	if env != "":
		_port = int(env)
	if OS.get_environment("RELAY_HOST") != "":
		_host = OS.get_environment("RELAY_HOST")
	_run_all()


func _run_all() -> void:
	var scenarios := [
		"host_welcome", "joiners", "send_routing", "room_full", "room_taken", "no_such_room",
		"bad_room_code", "proto_mismatch", "rejoin_with_token", "bye_then_token", "ping_rtt",
		"host_closes", "host_drops", "large_state_payload",
	]
	for scenario in scenarios:
		var result = yield(call("_s_" + scenario), "completed")
		if result == "":
			print("PASS ", scenario)
		else:
			print("FAIL %s: %s" % [scenario, result])
			_failed += 1
	_cleanup()
	quit(1 if _failed > 0 else 0)


# ---------------------------------------------------------------- helpers

func _pump_once() -> void:
	for rec in _recs:
		rec.client.poll()
	OS.delay_msec(2)


# Always yields at least once so callers can `yield(..., "completed")`.
func _wait(rec, event_name: String, timeout_ms: int = SCENARIO_TIMEOUT_MS):
	var deadline := OS.get_ticks_msec() + timeout_ms
	while true:
		yield(self, "idle_frame")
		_pump_once()
		var e = rec.take(event_name)
		if e != null:
			return e
		if OS.get_ticks_msec() > deadline:
			return null


func _quiet(ms: int = QUIET_MS) -> void:
	var deadline := OS.get_ticks_msec() + ms
	while OS.get_ticks_msec() < deadline:
		yield(self, "idle_frame")
		_pump_once()


func _connect_client(room: String, role: String, member_name: String, extra: Dictionary = {}):
	var rec := Rec.new(RelayClientScript.new())
	_recs.append(rec)
	var hello := {"room": room, "name": member_name, "role": role, "compat": {"game": "1.2.0.7", "dlc": "", "mods": "test"}, "token": ""}
	for k in extra:
		hello[k] = extra[k]
	var err: int = rec.client.connect_to_relay(_host, _port, hello)
	if err != OK:
		push_error("connect_to_relay failed: %d" % err)
	return rec


# Connects and waits for WELCOME; returns the Rec, or null on failure.
func _enter(room: String, role: String, member_name: String, extra: Dictionary = {}):
	var rec = _connect_client(room, role, member_name, extra)
	var e = yield(_wait(rec, "welcomed"), "completed")
	if e == null:
		return null
	return rec


func _drop(rec, send_bye: bool = false) -> void:
	rec.client.close(send_bye)
	_recs.erase(rec)


func _cleanup() -> void:
	for rec in _recs.duplicate():
		_drop(rec, false)


# Closes everything and lets the relay notice (so rooms are freed before the next scenario).
func _finish(result: String):
	_cleanup()
	yield(_quiet(150), "completed")
	return result


func _bytes(values: Array) -> PoolByteArray:
	return PoolByteArray(values)


# ---------------------------------------------------------------- scenarios

func _s_host_welcome():
	var host = _connect_client("TEST1", "host", "Octo")
	var e = yield(_wait(host, "welcomed"), "completed")
	if e == null:
		return yield(_finish("no WELCOME"), "completed")
	var result := ""
	if e.my_id < 1000:
		result = "member_id %d < 1000" % e.my_id
	elif e.host_id != e.my_id:
		result = "host_id %d != member_id %d" % [e.host_id, e.my_id]
	elif e.rejoined:
		result = "rejoined should be false"
	elif e.token.length() != 16:
		result = "token not 16 hex chars: '%s'" % e.token
	elif e.members.size() != 1 or e.members[0].name != "Octo":
		result = "members wrong: %s" % str(e.members)
	elif e.host_compat.get("mods", "") != "test":
		result = "host_compat missing: %s" % str(e.host_compat)
	return yield(_finish(result), "completed")


func _s_joiners():
	var host = yield(_enter("JOIN01", "host", "H"), "completed")
	var a = yield(_enter("JOIN01", "join", "A"), "completed")
	var b = yield(_enter("JOIN01", "join", "B"), "completed")
	if host == null or a == null or b == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	var result := ""
	var host_id: int = host.client.my_id
	var c = yield(_enter("JOIN01", "join", "C"), "completed")
	if c == null:
		return yield(_finish("C got no WELCOME"), "completed")
	yield(_quiet(), "completed")
	if host.count("member_joined") != 3:
		result = "host saw %d MEMBER_JOINED, want 3" % host.count("member_joined")
	elif a.count("member_joined") != 2 or b.count("member_joined") != 1 or c.count("member_joined") != 0:
		result = "MEMBER_JOINED counts a=%d b=%d c=%d" % [a.count("member_joined"), b.count("member_joined"), c.count("member_joined")]
	elif c.client.host_id != host_id:
		result = "C sees wrong host id"
	return yield(_finish(result), "completed")


func _s_send_routing():
	var host = yield(_enter("ROUTE1", "host", "H"), "completed")
	var a = yield(_enter("ROUTE1", "join", "A"), "completed")
	var b = yield(_enter("ROUTE1", "join", "B"), "completed")
	if host == null or a == null or b == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	var result := ""
	for channel in [RelayClientScript.CH_CONTROL, RelayClientScript.CH_EVENTS, RelayClientScript.CH_STATE]:
		for r in [host, a, b]:
			r.events.clear()
		var payload := _bytes([channel, 7, 8, 9, 255])
		a.client.send(0, channel, payload)
		var eh = yield(_wait(host, "data"), "completed")
		var eb = yield(_wait(b, "data"), "completed")
		yield(_quiet(), "completed")
		if eh == null or eb == null:
			return yield(_finish("broadcast on channel %d not delivered (host=%s b=%s)" % [channel, str(eh != null), str(eb != null)]), "completed")
		for e in [eh, eb]:
			if e.src != a.client.my_id or e.channel != channel or e.payload != payload:
				return yield(_finish("broadcast on channel %d wrong: src=%d ch=%d payload=%s" % [channel, e.src, e.channel, str(e.payload)]), "completed")
		if a.count("data") != 0:
			return yield(_finish("sender received its own broadcast on channel %d" % channel), "completed")
		# Targeted: host -> B only.
		for r in [host, a, b]:
			r.events.clear()
		host.client.send(b.client.my_id, channel, payload)
		var tb = yield(_wait(b, "data"), "completed")
		yield(_quiet(), "completed")
		if tb == null or tb.src != host.client.my_id or tb.channel != channel or tb.payload != payload:
			return yield(_finish("targeted send on channel %d not delivered correctly" % channel), "completed")
		if a.count("data") != 0 or host.count("data") != 0:
			return yield(_finish("targeted send on channel %d leaked to others" % channel), "completed")
	return yield(_finish(result), "completed")


func _s_room_full():
	var host = yield(_enter("FULL01", "host", "H"), "completed")
	var joiners := []
	for i in 3:
		var j = yield(_enter("FULL01", "join", "J%d" % i), "completed")
		if j == null:
			return yield(_finish("joiner %d got no WELCOME" % i), "completed")
		joiners.append(j)
	if host == null:
		return yield(_finish("host got no WELCOME"), "completed")
	var fifth = _connect_client("FULL01", "join", "J5")
	var e = yield(_wait(fifth, "rejected"), "completed")
	var result := ""
	if e == null:
		result = "no REJECT for 5th member"
	elif e.reason != "room_full":
		result = "reason %s, want room_full" % e.reason
	return yield(_finish(result), "completed")


func _s_room_taken():
	var host = yield(_enter("TEST1", "host", "H1"), "completed")
	if host == null:
		return yield(_finish("first host got no WELCOME"), "completed")
	var second = _connect_client("TEST1", "host", "H2")
	var e = yield(_wait(second, "rejected"), "completed")
	var result := ""
	if e == null:
		result = "no REJECT for second host"
	elif e.reason != "room_taken":
		result = "reason %s, want room_taken" % e.reason
	return yield(_finish(result), "completed")


func _reject_case(room: String, role: String, extra: Dictionary, want: String):
	var rec = _connect_client(room, role, "X", extra)
	var e = yield(_wait(rec, "rejected"), "completed")
	var result := ""
	if e == null:
		result = "no REJECT (wanted %s)" % want
	elif e.reason != want:
		result = "reason %s, want %s" % [e.reason, want]
	elif rec.count("connection_lost") != 0:
		result = "connection_lost emitted after REJECT"
	if result == "":
		yield(_quiet(700), "completed")
		if rec.count("connection_lost") != 0:
			result = "connection_lost emitted after REJECT"
	return yield(_finish(result), "completed")


func _s_no_such_room():
	return yield(_reject_case("NOPE", "join", {}, "no_such_room"), "completed")


func _s_bad_room_code():
	return yield(_reject_case("ab", "host", {}, "bad_room_code"), "completed")


func _s_proto_mismatch():
	return yield(_reject_case("PROTO1", "host", {"proto": 2}, "proto_mismatch"), "completed")


func _s_rejoin_with_token():
	var host = yield(_enter("REJOIN", "host", "H"), "completed")
	var a = yield(_enter("REJOIN", "join", "A"), "completed")
	var b = yield(_enter("REJOIN", "join", "B"), "completed")
	if host == null or a == null or b == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	var a_id: int = a.client.my_id
	var a_token: String = a.client.token
	host.events.clear()
	b.events.clear()
	_drop(a, false)
	var lh = yield(_wait(host, "member_left"), "completed")
	var lb = yield(_wait(b, "member_left"), "completed")
	if lh == null or lb == null or lh.id != a_id or lb.id != a_id:
		return yield(_finish("others did not get MEMBER_LEFT for %d" % a_id), "completed")
	var again = _connect_client("REJOIN", "join", "A", {"token": a_token})
	var w = yield(_wait(again, "welcomed"), "completed")
	if w == null:
		return yield(_finish("token rejoin got no WELCOME"), "completed")
	var result := ""
	if w.my_id != a_id or not w.rejoined:
		result = "rejoin gave id=%d rejoined=%s, want id=%d true" % [w.my_id, str(w.rejoined), a_id]
	else:
		var jh = yield(_wait(host, "member_joined"), "completed")
		var jb = yield(_wait(b, "member_joined"), "completed")
		if jh == null or jb == null or jh.id != a_id or not jh.rejoined or not jb.rejoined:
			result = "others did not get MEMBER_JOINED rejoined=true"
	return yield(_finish(result), "completed")


func _s_bye_then_token():
	var host = yield(_enter("BYE001", "host", "H"), "completed")
	var a = yield(_enter("BYE001", "join", "A"), "completed")
	if host == null or a == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	var a_id: int = a.client.my_id
	var a_token: String = a.client.token
	host.events.clear()
	_drop(a, true)
	var lh = yield(_wait(host, "member_left"), "completed")
	if lh == null or lh.id != a_id:
		return yield(_finish("host did not get MEMBER_LEFT after BYE"), "completed")
	var again = _connect_client("BYE001", "join", "A", {"token": a_token})
	var w = yield(_wait(again, "welcomed"), "completed")
	var result := ""
	if w == null:
		result = "no WELCOME after BYE + token"
	elif w.my_id == a_id or w.rejoined:
		result = "BYE should forget the member: id=%d rejoined=%s" % [w.my_id, str(w.rejoined)]
	return yield(_finish(result), "completed")


func _s_ping_rtt():
	var host = yield(_enter("PING01", "host", "H"), "completed")
	if host == null:
		return yield(_finish("no WELCOME"), "completed")
	var e = yield(_wait(host, "rtt"), "completed")
	var result := ""
	if e == null:
		result = "no rtt_updated"
	elif e.rtt < 0.0 or e.rtt > 1000.0:
		result = "implausible rtt %f" % e.rtt
	elif host.client.rtt_ms != e.rtt:
		result = "rtt_ms property does not match the signal"
	return yield(_finish(result), "completed")


func _host_leaves_case(room: String, send_bye: bool):
	var host = yield(_enter(room, "host", "H"), "completed")
	var a = yield(_enter(room, "join", "A"), "completed")
	var b = yield(_enter(room, "join", "B"), "completed")
	if host == null or a == null or b == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	_drop(host, send_bye)
	var ea = yield(_wait(a, "room_closed"), "completed")
	var eb = yield(_wait(b, "room_closed"), "completed")
	if ea == null or eb == null:
		return yield(_finish("others did not get ROOM_CLOSED"), "completed")
	var result := ""
	if ea.reason != "host_left":
		result = "reason %s, want host_left" % ea.reason
	yield(_quiet(900), "completed")
	if a.count("connection_lost") != 0 or b.count("connection_lost") != 0:
		result = "connection_lost emitted after ROOM_CLOSED"
	elif a.client.is_open() or b.client.is_open():
		result = "client still open after ROOM_CLOSED"
	else:
		# The room is gone: a new host can take the code immediately.
		var again = yield(_enter(room, "host", "H2"), "completed")
		if again == null:
			result = "room code not reusable after close"
	return yield(_finish(result), "completed")


func _s_host_closes():
	return yield(_host_leaves_case("CLOSE1", true), "completed")


func _s_host_drops():
	return yield(_host_leaves_case("CLOSE2", false), "completed")


func _s_large_state_payload():
	var host = yield(_enter("BIG001", "host", "H"), "completed")
	var a = yield(_enter("BIG001", "join", "A"), "completed")
	if host == null or a == null:
		return yield(_finish("a client got no WELCOME"), "completed")
	var payload := PoolByteArray()
	for i in 4000:
		payload.append((i * 31 + 7) % 256)
	host.client.send(0, RelayClientScript.CH_STATE, payload)
	var e = yield(_wait(a, "data"), "completed")
	var result := ""
	if e == null:
		result = "4000-byte CH_STATE payload not delivered"
	elif e.channel != RelayClientScript.CH_STATE or e.src != host.client.my_id:
		result = "wrong channel/src"
	elif e.payload != payload:
		result = "payload corrupted (got %d bytes)" % e.payload.size()
	return yield(_finish(result), "completed")
