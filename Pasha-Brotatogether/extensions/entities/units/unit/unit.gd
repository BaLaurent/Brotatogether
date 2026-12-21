extends "res://entities/units/unit/unit.gd"

# THIS IS CURRENTLY A DUPE, hopefully that won't be a problem
enum EntityState {
	ENTITY_STATE_NETWORK_ID,

	ENTITY_STATE_X_POS,
	ENTITY_STATE_Y_POS,
	ENTITY_STATE_X_MOVE,
	ENTITY_STATE_Y_MOVE,
	ENTITY_STATE_CURRENT_HP,
	ENTITY_STATE_MAX_HP,
	ENTITY_STATE_SPRITE_SCALE,

	# Player-specific entity state.
	ENTITY_STATE_PLAYER_GOLD,
	ENTITY_STATE_PLAYER_CURRENT_XP,
	ENTITY_STATE_PLAYER_NEXT_LEVEL_XP,
	ENTITY_STATE_PLAYER_NUM_UPGRADES,
	ENTITY_STATE_PLAYER_WEAPONS,
	ENTITY_STATE_PLAYER_LEVEL,
}

enum WeaponState {
	WEAPON_STATE_X_POS,
	WEAPON_STATE_Y_POS,
	WEAPON_STATE_ROTATION,
	WEAPON_STATE_SPRITE_ROTATION,
	WEAPON_STATE_IS_SHOOTING,
}


func take_damage(value: int, args: TakeDamageArgs) -> Array:
	if self.in_multiplayer_game and not self.is_host:
		return []
	return .take_damage(value, args)


func _on_Hurtbox_area_entered(hitbox: Area2D) -> void :
	if self.in_multiplayer_game and not self.is_host:
		return
	._on_Hurtbox_area_entered(hitbox)


func flash()->void :
	if self.in_multiplayer_game and self.is_host:
		self.brotatogether_options.batched_unit_flashes[self.network_id] = true
	.flash()


func die(args: = Entity.DieArgs.new())->void :
	if self.in_multiplayer_game and self.is_host:
		self.brotatogether_options.batched_enemy_deaths[self.network_id] = true
	.die(args)


# 1.2 border runners (Iguanodon, Oviraptor: go_towards_border_opposite_movement_behavior)
# leave through Entity.despawn(), which skips die() -- without this the client never heard
# they were gone and kept them frozen on screen until the wave ended.
func despawn() -> void:
	if self.in_multiplayer_game and self.is_host and not dead:
		self.brotatogether_options.batched_enemy_deaths[self.network_id] = true
	.despawn()


# Client replicas are positioned by main.gd's snapshot interpolation (client_interp.gd); only
# the host's own solo-test ghosts have no interpolation and still snap here.
func update_client_enemy(unit_dict : Dictionary) -> void:
	if self.is_host:
		set_deferred("position", Vector2(unit_dict["X_POS"], unit_dict["Y_POS"]))

	# MOVE_X/Y arrive quantized x100 as ints (see main.gd _quantize_dir) -- restore to floats.
	_current_movement.x = unit_dict["MOVE_X"] / 100.0
	_current_movement.y = unit_dict["MOVE_Y"] / 100.0

	var modulate_a = unit_dict["MODULATE_A"]
	var modulate_r = unit_dict["MODULATE_R"]
	var modulate_g = unit_dict["MODULATE_G"]
	var modulate_b = unit_dict["MODULATE_B"]

	sprite.self_modulate = Color8(modulate_r, modulate_g, modulate_b, modulate_a)

	# Both callers already defer update_client_enemy: no second deferral per replica per snapshot.
	_update_client_animation(unit_dict.get("MIRRORED", null))


# Host-sent facing wins over the movement-derived one (see main.gd ENEMY_ROW_BYTES). Pets ride
# a dict without it (null): movement facing as before.
func _update_client_animation(mirrored) -> void:
	update_animation(_current_movement)
	if mirrored != null:
		sprite.scale.x = - abs(sprite.scale.x) if mirrored else abs(sprite.scale.x)


# Position is not set here: main.gd interpolates remote players from the stream of reported
# positions. The reported movement only drives facing and the walk animation.
func update_external_player_position(player_dict : Dictionary) -> void:

	self.sprite.scale.x  = player_dict[EntityState.ENTITY_STATE_SPRITE_SCALE]

	self._current_movement.x  = player_dict[EntityState.ENTITY_STATE_X_MOVE]
	self._current_movement.y  = player_dict[EntityState.ENTITY_STATE_Y_MOVE]

	if not dead:
		self.update_animation(_current_movement)


static func _dict_has_value(d : Dictionary, key) -> bool:
	return d.has(key) and d[key] != null


# True for the replica of another machine's player (its device is remapped to >= 50). Its
# position comes from interpolation, so it must not also dead-reckon from the last reported
# movement vector (that is what made remote players run ahead and snap back).
var _bt_remote_player := 0   # 0 = not decided yet, 1 = remote replica, -1 = anything else

func _is_remote_player() -> bool:
	if _bt_remote_player == 0:
		var device = null
		if _current_movement_behavior != null:
			device = _current_movement_behavior.get("device")
		_bt_remote_player = 1 if (device != null and device >= 50) else -1
	return _bt_remote_player > 0


func get_move_input() -> Vector2:
	if self.in_multiplayer_game and _is_remote_player():
		return Vector2.ZERO
	return .get_move_input()


# Applies the host's authoritative per-player fields. A dict can legitimately lack a field
# (a client's position report carries no gold/xp/hp), and emitting the signals with Nil
# crashed every receiver, so each field is applied only when present.
func update_client_player(player_dict : Dictionary, player_index : int) -> void:
	if _dict_has_value(player_dict, EntityState.ENTITY_STATE_PLAYER_CURRENT_XP) \
			and _dict_has_value(player_dict, EntityState.ENTITY_STATE_PLAYER_NEXT_LEVEL_XP):
		var current_xp = player_dict[EntityState.ENTITY_STATE_PLAYER_CURRENT_XP]
		var next_level_xp = player_dict[EntityState.ENTITY_STATE_PLAYER_NEXT_LEVEL_XP]
		RunData.players_data[player_index].current_xp = current_xp
		RunData.emit_signal("xp_added", current_xp, next_level_xp, player_index)

	var should_send_hp_signal = false
	if _dict_has_value(player_dict, EntityState.ENTITY_STATE_CURRENT_HP):
		var current_hp = player_dict[EntityState.ENTITY_STATE_CURRENT_HP]
		if current_hp != self.current_stats.health:
			should_send_hp_signal = true
		self.current_stats.health = current_hp
	if _dict_has_value(player_dict, EntityState.ENTITY_STATE_MAX_HP):
		var max_hp = player_dict[EntityState.ENTITY_STATE_MAX_HP]
		if max_hp != self.max_stats.health:
			should_send_hp_signal = true
		self.max_stats.health = max_hp
	if should_send_hp_signal:
		self.emit_signal("health_updated", self, self.current_stats.health, self.max_stats.health)

	if _dict_has_value(player_dict, EntityState.ENTITY_STATE_PLAYER_LEVEL):
		RunData.players_data[player_index].current_level = player_dict[EntityState.ENTITY_STATE_PLAYER_LEVEL]
	if _dict_has_value(player_dict, EntityState.ENTITY_STATE_PLAYER_GOLD):
		var current_gold = player_dict[EntityState.ENTITY_STATE_PLAYER_GOLD]
		RunData.players_data[player_index].gold = current_gold
		RunData.emit_signal("gold_changed", current_gold, player_index)


	# Weapon rows: [sprite_rot*1000, rot*1000, sprite_x*100, sprite_y*100, is_shooting] per
	# weapon (see main.gd WEAPON_ROW_STRIDE); ints gzip far smaller than per-weapon dicts.
	if not _dict_has_value(player_dict, EntityState.ENTITY_STATE_PLAYER_WEAPONS):
		return
	var weapon_rows = player_dict[EntityState.ENTITY_STATE_PLAYER_WEAPONS]
	var weapon_count = int(min(int(weapon_rows.size() / 5), self.current_weapons.size()))
	for weapon_index in weapon_count:
		var base = weapon_index * 5
		var weapon = self.current_weapons[weapon_index]

		weapon.sprite.position.x = weapon_rows[base + 2] / 100.0
		weapon.sprite.position.y = weapon_rows[base + 3] / 100.0
		weapon.sprite.rotation = weapon_rows[base] / 1000.0
		weapon.rotation = weapon_rows[base + 1] / 1000.0
		weapon._is_shooting = weapon_rows[base + 4] != 0
		weapon._current_cooldown = 9999
