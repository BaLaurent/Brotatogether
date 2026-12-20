extends Reference

# Snapshot interpolation for client-side replicas. Positions arrive ~30 times a second, each
# stamped with the sender's clock; a replica is drawn INTERP_DELAY_MS behind the newest
# snapshot so it always has two samples to blend between instead of snapping to each one.
#
# Two clocks feed it:
#  - host snapshots: push() takes the host's tick count, observe_clock() learns the offset
#    between the host's clock and ours (see render_time()).
#  - positions the host receives from its clients (no sender stamp): use_local_clock() makes
#    push() take the local receive time and render_time() the local clock.

const MAX_SAMPLES := 8
const MAX_EXTRAPOLATION_MS := 100
const CLOCK_WINDOW := 60
const INTERP_DELAY_MS := 100
# A jump this long between two consecutive samples is a teleport (pooled node reuse, border
# wrap): blending across it would drag the replica through the whole map.
const TELEPORT_DIST := 500.0

var delay_ms : int = INTERP_DELAY_MS
# Set by sample() when render_t is past the newest sample (the buffer ran dry). The caller
# clears it before a batch of samples and reads it afterwards.
var underran := false

var _times := {}   # id -> Array of sample times (ms, strictly increasing)
var _points := {}  # id -> Array of Vector2, parallel to _times
var _offsets := []   # last CLOCK_WINDOW values of (local receive ms - host ms)
var _offset : int = 0
var _has_clock := false
var _local_clock := false


# Samples carry the local receive time instead of a sender stamp; render_time() is then just
# the local clock minus `delay`.
func use_local_clock(delay : int) -> void:
	_local_clock = true
	_has_clock = true
	delay_ms = delay


# Feed one snapshot's host stamp and the local time it arrived. The offset is the minimum
# over the last CLOCK_WINDOW snapshots: the least-delayed packet pins the clock, jitter only
# ever makes packets look later.
func observe_clock(host_t : int, recv_ms : int) -> void:
	if _local_clock:
		return
	_offsets.push_back(recv_ms - host_t)
	if _offsets.size() > CLOCK_WINDOW:
		_offsets.pop_front()
	var best : int = _offsets[0]
	for o in _offsets:
		if o < best:
			best = o
	_offset = best
	_has_clock = true


func has_clock() -> bool:
	return _has_clock


# The timestamp (in the same clock push() uses) a replica should be drawn at right now.
func render_time(now_ms : int) -> int:
	if _local_clock:
		return now_ms - delay_ms
	return now_ms - _offset - delay_ms


func has(id) -> bool:
	return _times.has(id)


func forget(id) -> void:
	_times.erase(id)
	_points.erase(id)


func clear() -> void:
	_times.clear()
	_points.clear()


func push(id, t : int, pos : Vector2) -> void:
	if not _times.has(id):
		_times[id] = [t]
		_points[id] = [pos]
		return
	var ts : Array = _times[id]
	var ps : Array = _points[id]
	var last = ts.size() - 1
	if t < ts[last]:
		return   # reordered datagram: never rewind
	if t == ts[last]:
		ps[last] = pos
		return
	if pos.distance_to(ps[last]) > TELEPORT_DIST:
		ts.clear()
		ps.clear()
	ts.push_back(t)
	ps.push_back(pos)
	if ts.size() > MAX_SAMPLES:
		ts.pop_front()
		ps.pop_front()


# Position at render_t. The caller checks has(id) first. Before the oldest sample the oldest
# is returned (a fresh replica waits where it spawned); past the newest the last velocity is
# extrapolated for at most MAX_EXTRAPOLATION_MS, then the replica holds still.
func sample(id, render_t : int) -> Vector2:
	var ts : Array = _times[id]
	var ps : Array = _points[id]
	var last = ts.size() - 1
	if render_t <= ts[0]:
		return ps[0]
	if render_t >= ts[last]:
		if render_t > ts[last]:
			underran = true
		if last == 0:
			return ps[0]
		var gap = ts[last] - ts[last - 1]
		var over = min(render_t - ts[last], MAX_EXTRAPOLATION_MS)
		return ps[last] + (ps[last] - ps[last - 1]) * (float(over) / float(gap))
	for i in range(1, last + 1):
		if render_t <= ts[i]:
			var seg = ts[i] - ts[i - 1]
			return ps[i - 1].linear_interpolate(ps[i], float(render_t - ts[i - 1]) / float(seg))
	return ps[last]


# Drop every id whose newest sample is older than `before_t` (nodes that died or never
# spawned leave their buffers behind).
func prune(before_t : int) -> void:
	var stale := []
	for id in _times:
		var ts : Array = _times[id]
		if ts[ts.size() - 1] < before_t:
			stale.push_back(id)
	for id in stale:
		forget(id)
