extends "res://ui/menus/global/popup_manager.gd"

# Vanilla resolves a shop item's player from FocusEmulatorSignal, which only knows the control the
# last emulator signal named. When a focus/unfocus fires for another control (a remote player's
# cursor driven over the network, or the native focus), it logs "Focus emulator signal not
# triggered" and falls back to player 0: the popup opens on the host's panel (issue #7, 210 errors
# in one real session). The panel that owns the control knows its player: use it.

const FOCUS_MISS_LOG_MAX := 20

var _bt_focus_misses := 0


func _get_player_index_for_control(control: Control) -> int:
	if not RunData.is_coop_run:
		return 0
	var idx = FocusEmulatorSignal.get_player_index(control)
	if idx >= 0:
		return idx
	var owner_idx = _bt_owner_player_index(control)
	if _bt_focus_misses < FOCUS_MISS_LOG_MAX:
		_bt_focus_misses += 1
		var cls = control.get_script().resource_path.get_file() if control.get_script() != null else control.get_class()
		print("BTFOCUSMISS owner=%d class=%s path=%s" % [owner_idx, cls, str(control.get_path())])
	if owner_idx >= 0:
		return owner_idx
	return ._get_player_index_for_control(control)


static func _bt_owner_player_index(control: Node) -> int:
	var node = control
	while node != null:
		if node is CoopShopPlayerContainer or node is UpgradesUIPlayerContainer:
			return node.player_index
		node = node.get_parent()
	return -1
