extends "res://ui/menus/global/focus_emulator.gd"

# Devices of remote players start at 100 (character_selection.gd: _add_player(100 + index)).
# Nothing local ever drives them: their cursors only move through bt_set_remote_focus.
const REMOTE_DEVICE_MIN := 50


# Typing in a chat box must not drive the menu cursor (Enter used to confirm a pick).
func _handle_input(event:InputEvent) -> bool:
	if is_instance_valid(focused_control) and focused_control.get_focus_owner() is LineEdit:
		return false
	return ._handle_input(event)


# The native focus is the local player's. A remote player's emulator following it dragged
# every remote cursor along with the local one.
func _on_focus_changed(control: Control) -> void:
	if _device >= REMOTE_DEVICE_MIN:
		return
	._on_focus_changed(control)


func _get_focus_neighbour_for_event(event: InputEvent, target: Control)->GetFocusNeighbourForEventResult:
	if _device >= REMOTE_DEVICE_MIN:
		return GetFocusNeighbourForEventResult.new()
	
	return ._get_focus_neighbour_for_event(event,target)


# Move this emulator's cursor to a control on behalf of a remote player. Same bookkeeping as
# _set_focused_control_with_style, minus the two things that only make sense for the local
# player: releasing the native focus owner (it may be the local player's chat box) and
# scrolling the shared grid to the control.
func bt_set_remote_focus(control: Control) -> void:
	if not is_instance_valid(control) or control == focused_control:
		return
	var previous := focused_control
	_clear_focused_control()
	_connect_focused_control(control)
	focused_control = control
	_focused_control_index = control.get_index()
	_focused_parent = control.get_parent()
	_set_focus_style(control)
	if is_instance_valid(previous):
		FocusEmulatorSignal.emit(previous, "focus_exited", player_index)
	FocusEmulatorSignal.emit(control, "focus_entered", player_index)
