extends "res://ui/menus/shop/coop_shop.gd"
const BT_VERBOSE := false   # per-shop BTSTATS stat dumps (two-machine debugging only)
const CarouselKeys = preload("res://mods-unpacked/Pasha-Brotatogether/ui/shop/carousel_keys.gd")
const SteamConnectionScript = preload("res://mods-unpacked/Pasha-Brotatogether/steam_connection.gd")
const MT_SCENE_READY = SteamConnectionScript.MessageType.MESSAGE_TYPE_SCENE_READY
const SHOP_SCREEN := "shop"

# Shop item strings on the wire are the item id, suffixed "#<n>" for the n-th (n > 0) shop
# item with that same id in the container, so duplicates stay addressable.
const SHOP_ITEM_OCC_SEPARATOR := "#"
const RESYNC_INTERVAL_MS := 1000
const REJOIN_PULL_INTERVAL_S := 1.2   # client rebuilt by a RESYNC: how often it asks the host for the shop state

# Every stat key the shop stat panels display (stats_container.tscn exports, lowercased
# the way StatContainer hashes them). The HOST ships Utils.get_stat for each of these
# per player in the shop packet so clients can show true remote-player stats out of
# combat. String keys on the wire (self-documenting; gzip eats the repetition).
const SYNCED_STAT_KEYS = [
	"stat_max_hp", "stat_hp_regeneration", "stat_lifesteal", "stat_percent_damage",
	"stat_melee_damage", "stat_ranged_damage", "stat_elemental_damage",
	"stat_attack_speed", "stat_crit_chance", "stat_engineering", "stat_range",
	"stat_armor", "stat_dodge", "stat_speed", "stat_luck", "stat_harvesting",
	"consumable_heal", "burning_cooldown_reduction", "burning_spread", "bounce",
	"piercing", "piercing_damage", "damage_against_bosses", "pct_enemy_speed",
	"enemy_speed", "pct_number_of_enemies", "number_of_enemies", "enemy_damage",
	"explosion_size", "explosion_damage", "chance_double_gold", "chance_heal_on_gold",
	"heal_when_pickup_gold", "items_price", "item_box_gold", "free_rerolls",
	"xp_gain", "pickup_range", "knockback", "trees",
	"structure_attack_speed", "structure_range",
]


var steam_connection
var brotatogether_options


# The reroll button inits its tint from LOCAL gold before the host's post-harvest
# echo lands on clients, so it opened dark even when affordable. Re-tinted one frame
# after shop open (deferred from the ext _ready below) and on every shop packet.
func _bt_refresh_affordability_all() -> void:
	for pi in RunData.get_player_count():
		var rb = _get_reroll_button(pi)
		if rb != null and rb.has_method("set_color_from_currency"):
			rb.set_color_from_currency(RunData.get_player_gold(pi))
		var cont = _get_shop_items_container(pi)
		if cont != null:
			for shop_it in cont._shop_items:
				if shop_it != null and is_instance_valid(shop_it) and shop_it.has_method("update_color"):
					shop_it.update_color()



var in_multiplayer_game = false

var player_in_scene = [true, false, false, false]
var waiting_to_start_shop = false
# BTSHOPREADY / BTSHOPSTATUS: ms from this shop's _ready until it opened (client: the host's
# first shop packet; host: every member reporting the shop scene, by its reliable SCENE_READY
# sent from the client's _ready, or by its 1 Hz STATUS as a fallback). Until then a client's GO
# is disabled and every other press is ignored.
var _bt_shop_enter_ms := 0

var _bt_last_sent_focus := ""
# Player index -> the last cursor that player sent us. A rebuild of its panel from the host's
# state puts it back: the host's view of another player's cursor lags (and is empty while the
# host rebuilds that player's panel), the player's own message does not.
var _bt_remote_focus := {}

var _bt_last_resync_request_ms := -RESYNC_INTERVAL_MS
var _bt_last_miss_log_ms := -RESYNC_INTERVAL_MS
var _bt_resync_served_ms := {}


func _ready():
	steam_connection = $"/root/SteamConnection"

	brotatogether_options = $"/root/BrotogetherOptions"
	in_multiplayer_game = brotatogether_options.in_multiplayer_game

	if in_multiplayer_game:
		print("BTSHOP enter wave=%d idx=%d" % [RunData.current_wave, steam_connection.get_my_index()])
		_bt_shop_enter_ms = OS.get_ticks_msec()
		steam_connection.connect("net_message", self, "_on_net_message")
		waiting_to_start_shop = true
		# Initial affordability tint (reroll button opened dark from stale local gold).
		call_deferred("_bt_refresh_affordability_all")
		# 9 / 0 page every player's carousel. This has to be a
		# last-added child: the FocusEmulators under this scene swallow the keys before this
		# script's own _input would ever see them (see ui/shop/carousel_keys.gd).
		var carousel_keys = CarouselKeys.new()
		carousel_keys.name = "BtCarouselKeys"
		carousel_keys.shop = self
		add_child(carousel_keys)

		steam_connection.connect("client_status_received", self, "_client_status_received")
		steam_connection.connect("shop_lobby_update", self, "_update_shop")
		steam_connection.connect("client_shop_go_button_pressed", self, "_client_shop_go_button_pressed")
		steam_connection.connect("client_shop_discard_weapon", self, "_client_shop_discard_weapon")
		steam_connection.connect("client_shop_combine_weapon", self, "_client_shop_combine_weapon")
		steam_connection.connect("client_shop_buy_item", self, "_client_shop_buy_item")
		steam_connection.connect("client_shop_buy_item_choice", self, "_client_shop_buy_item_choice")
		steam_connection.connect("client_shop_dismantle_item", self, "_client_shop_dismantle_item")
		steam_connection.connect("client_shop_meca_upgrade", self, "_client_shop_meca_upgrade")
		steam_connection.connect("client_shop_reroll", self, "_client_shop_reroll")
		steam_connection.connect("client_shop_lock_item", self, "_client_shop_lock_item")
		steam_connection.connect("client_shop_unlock_item", self, "_client_shop_unlock_item")
		steam_connection.connect("shop_focus_received", self, "_on_shop_focus_received")
		steam_connection.connect("client_shop_requested", self, "send_shop_state")
		steam_connection.connect("receive_leave_shop", self, "_receive_leave_shop")
		steam_connection.connect("player_left_run", self, "_on_player_left_run")

		if not steam_connection.is_host():
			# Tell the host at once (reliable) instead of waiting for the next 1 Hz STATUS, and grey
			# GO out until the host's first shop packet (_update_shop re-enables it).
			_get_go_button(steam_connection.get_my_index()).disabled = true
			steam_connection.send_message(MT_SCENE_READY, {"SCREEN": SHOP_SCREEN}, 0)
		if steam_connection.is_host():
			steam_connection.send_host_entered_shop()
		elif not steam_connection.take_resync_for("shop").empty():
			# This shop was loaded by a RESYNC (the client dropped and came back): the host will not
			# volunteer a shop state, so keep asking until the first one lands.
			print("BTREJOIN shop rebuilt wave=%d idx=%d" % [RunData.current_wave, steam_connection.get_my_index()])
			var pull_timer := Timer.new()
			pull_timer.wait_time = REJOIN_PULL_INTERVAL_S
			var _err_pull = pull_timer.connect("timeout", self, "_bt_rejoin_pull_tick", [pull_timer])
			add_child(pull_timer)
			pull_timer.start()
			call_deferred("_bt_rejoin_pull_tick", pull_timer)


func _process(_delta):
	if in_multiplayer_game:
		if waiting_to_start_shop:
			if steam_connection.is_host():
				var all_players_entered = true
				for player_index in RunData.get_player_count():
					if not player_in_scene[player_index] and not steam_connection.left_players.has(player_index):
						all_players_entered = false
						break
				if all_players_entered:
					waiting_to_start_shop = false
					print("BTSHOPREADY wave=%d idx=0 ms=%d" % [RunData.current_wave, OS.get_ticks_msec() - _bt_shop_enter_ms])

					# Initial shop state, all players can break focus
					send_shop_state([0,1,2,3])
		_check_for_focus_change()
		_bt_hide_offpage_popups()


func _client_status_received(client_data : Dictionary, player_index : int) -> void:
	if waiting_to_start_shop:
		if client_data["CURRENT_SCENE"] == get_tree().current_scene.name:
			player_in_scene[player_index] = true
		print("BTSHOPSTATUS wave=%d p%d ms=%d scene=%s" % [RunData.current_wave, player_index, OS.get_ticks_msec() - _bt_shop_enter_ms, client_data["CURRENT_SCENE"]])


func _on_net_message(message_type : int, data : Dictionary, sender_index : int) -> void:
	if message_type == MT_SCENE_READY:
		if steam_connection.is_host() and waiting_to_start_shop and sender_index >= 0 and str(data.get("SCREEN", "")) == SHOP_SCREEN:
			player_in_scene[sender_index] = true
			print("BTSHOPSTATUS wave=%d p%d ms=%d scene=ready" % [RunData.current_wave, sender_index, OS.get_ticks_msec() - _bt_shop_enter_ms])
		return
	if message_type != SteamConnectionScript.MessageType.MESSAGE_TYPE_SHOP_RESYNC_REQUEST:
		return
	if steam_connection.is_host() and sender_index >= 0 and not waiting_to_start_shop:
		_bt_serve_resync(sender_index, bool(data.get("OWN", true)))


# Host: re-send the shop state to the requesting player (the broadcast also refreshes every other
# peer's view of that player). own=false: the requester missed another player's cursor, so only
# the other panels need a refresh and its own (cursor included) is left alone. At most once per
# second per player.
func _bt_serve_resync(player_index : int, own : bool) -> void:
	var now := OS.get_ticks_msec()
	if now - _bt_resync_served_ms.get(player_index, -RESYNC_INTERVAL_MS) < RESYNC_INTERVAL_MS:
		return
	_bt_resync_served_ms[player_index] = now
	send_shop_state([player_index] if own else [])


func _on_shop_item_focused(shop_item: ShopItem, player_index : int) -> void:
	if in_multiplayer_game and waiting_to_start_shop and player_index != steam_connection.get_my_index():
		return
	._on_shop_item_focused(shop_item, player_index)
	if in_multiplayer_game:
		_bt_hide_offpage_popup(player_index)   # the popup manager just displayed it


# Until the host's first shop packet lands, a client's panels are empty and _reroll_price is
# still its default 0 -- which let anyone reroll for free during that window, and let presses
# act on an inventory that is not there yet. GO is also disabled meanwhile (_ready); this guard
# still covers the other presses and the harness, which calls _on_GoButton_pressed directly.
func _bt_client_shop_not_ready() -> bool:
	return in_multiplayer_game and not steam_connection.is_host() and waiting_to_start_shop


func _on_item_discard_button_pressed(weapon_data: WeaponData, player_index: int)->void :
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		if steam_connection.is_host():
			._on_item_discard_button_pressed(weapon_data, player_index)
			_bt_send_after_refocus(player_index)
		else:
			steam_connection.shop_weapon_discard(_string_for_weapon(weapon_data))
			_bt_close_own_popup()
	else:
		._on_item_discard_button_pressed(weapon_data, player_index)


func _client_shop_discard_weapon(weapon_string : String, player_index : int) -> void:
	# The named weapon can be gone on this side (a shop-state echo crossing the request, or a
	# host/client inventory divergence). Vanilla _on_item_discard_button_pressed dereferences
	# weapon_data immediately, so an unresolvable name must be dropped, not forwarded -- the
	# lock/unlock handlers below already do this.
	var weapon_to_discard = _weapon_for_string(weapon_string, player_index)
	if weapon_to_discard == null:
		print("WARNING - shop discard for unresolvable weapon ", weapon_string, " p", player_index, "; dropping")
		return
	_on_item_discard_button_pressed(weapon_to_discard, player_index)



func _on_GoButton_pressed(player_index: int) -> void:
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		_bt_request_go(player_index, not _player_pressed_go_button[player_index])
	else:
		._on_GoButton_pressed(player_index)


# Vanilla un-readies a player whose cursor leaves their GO. In multiplayer only the local
# player's own cursor counts. Every other cursor here is a mirror, moved by its owner's focus
# messages and by panel rebuilds: a mirror leaving its GO used to un-ready the LOCAL player (a
# client can only send its own GO state) and cost the host two full shop broadcasts, whose
# rebuilds moved mirrors again. That loop flooded a three-player shop until the clients froze
# (live, 2026-12-21). The owner's own machine reports its moves off GO.
func _on_GoButton_focus_exited(player_index: int) -> void:
	if in_multiplayer_game and player_index != steam_connection.get_my_index():
		return
	._on_GoButton_focus_exited(player_index)


func _receive_leave_shop() -> void:
	RunData.current_wave += 1
	var _error = get_tree().change_scene(MenuData.game_scene)


func _clear_go_button_pressed(player_index: int) -> void :
	if in_multiplayer_game:
		_bt_request_go(player_index, false)
	else:
		._clear_go_button_pressed(player_index)


# A GO state change: the host applies it, a client asks the host for its own player's (the
# host's shop packets bring every GO_PRESSED back).
func _bt_request_go(player_index: int, pressed: bool) -> void:
	if steam_connection.is_host():
		_bt_set_go(player_index, pressed)
	elif player_index == steam_connection.get_my_index():
		steam_connection.shop_go_button_pressed(pressed)


# Host: a client's GO message carries the state it wants, not a toggle.
func _client_shop_go_button_pressed(pressed : bool, player_index : int) -> void:
	_bt_set_go(player_index, pressed)


# Host: the only place a GO state changes. A request for the state a player already has sends
# nothing: it used to rebroadcast the whole shop twice, so a client repeating GO(false) on every
# shop packet fed itself. A change goes out once, and the last player to get ready starts the
# next wave.
func _bt_set_go(player_index: int, pressed: bool) -> void:
	if get_tree().paused or _player_pressed_go_button[player_index] == pressed:
		return
	if pressed:
		_player_pressed_go_button[player_index] = true
		var checkmark = _get_checkmark(player_index)
		if checkmark != null:
			checkmark.show()
		if _bt_leave_if_everyone_ready():
			return
	else:
		._clear_go_button_pressed(player_index)
	send_shop_state()


# Host: once every player still in the run is ready, everyone moves on to the next wave.
func _bt_leave_if_everyone_ready() -> bool:
	for i in RunData.get_player_count():
		if not _player_pressed_go_button[i] and not steam_connection.left_players.has(i):
			return false
	# A buy or reroll from this frame has not gone out yet, and the clients' RunData (which drives
	# their own player in the next wave) needs it.
	_bt_flush_post_action_state()
	RunData.current_wave += 1
	steam_connection.leave_shop()
	var _error = get_tree().change_scene(MenuData.game_scene)
	return true


func on_shop_item_bought(shop_item: ShopItem, player_index: int) -> void:
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		if steam_connection.is_host():
			.on_shop_item_bought(shop_item, player_index)
			_bt_send_after_refocus(player_index)
		else:
			steam_connection.shop_buy_item(_string_for_shop_item(shop_item), shop_item.item_data.is_meca, shop_item.effect_choice_selected)
	else:
		.on_shop_item_bought(shop_item, player_index)


func _client_shop_buy_item(item_string : String, player_index : int) -> void:
	_get_shop_items_container(player_index).on_shop_item_buy_button_pressed(_shop_item_for_string(item_string, player_index))


# 1.2: a meca shop item is only bought once one of its two effect options is chosen (the
# container refocuses the choice buttons instead), so the client's choice rides the buy.
func _client_shop_buy_item_choice(item_string : String, is_meca : bool, effect_choice : int, player_index : int) -> void:
	var shop_item = _shop_item_for_string(item_string, player_index, is_meca)
	if shop_item == null:
		return
	if is_meca:
		shop_item.effect_choice_selected = effect_choice
	_get_shop_items_container(player_index).on_shop_item_buy_button_pressed(shop_item)


# 1.2 dismantle (sell a shop offer for meca parts): host-authoritative like a buy. A client
# used to run it locally only -- its gold and meca parts changed on its own screen and the
# host never heard of it.
func on_shop_item_dismantled(shop_item: ShopItem, player_index: int) -> void:
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		if steam_connection.is_host():
			.on_shop_item_dismantled(shop_item, player_index)
			_bt_send_after_refocus(player_index)
		else:
			steam_connection.shop_dismantle_item(_string_for_shop_item(shop_item), shop_item.item_data.is_meca)
	else:
		.on_shop_item_dismantled(shop_item, player_index)


func _client_shop_dismantle_item(item_string : String, is_meca : bool, player_index : int) -> void:
	var shop_item = _shop_item_for_string(item_string, player_index, is_meca)
	if shop_item != null:
		_get_shop_items_container(player_index).on_shop_item_dismantle_button_pressed(shop_item)


# 1.2 meca upgrade of an owned weapon (item popup, costs meca parts). The client rolled the
# two stat options it chose from in its own popup, so it sends the finished weapon (vanilla's
# lossless serialize()) and which owned weapon -- by gear-container index, the order both
# sides' panels share -- it replaces.
func _on_item_meca_upgrade_selected(weapon_data: WeaponData, upgraded_weapon: WeaponData, player_index: int) -> void:
	if not in_multiplayer_game:
		._on_item_meca_upgrade_selected(weapon_data, upgraded_weapon, player_index)
		return
	if steam_connection.is_host():
		._on_item_meca_upgrade_selected(weapon_data, upgraded_weapon, player_index)
		_bt_send_after_refocus(player_index)
		return
	var weapons = _get_gear_container(player_index).weapons_container._elements.get_children()
	for weapon_index in weapons.size():
		if weapons[weapon_index].item == weapon_data:
			steam_connection.shop_meca_upgrade(weapon_index, upgraded_weapon.serialize())
			break
	_bt_close_own_popup()


func _client_shop_meca_upgrade(weapon_index : int, upgraded_weapon_dict : Dictionary, player_index : int) -> void:
	var weapons = _get_gear_container(player_index).weapons_container._elements.get_children()
	if weapon_index < 0 or weapon_index >= weapons.size() or not upgraded_weapon_dict.has("my_id"):
		return
	var upgraded = _bt_rebuild_full(ItemService.get_element_safe(ItemService.weapons, upgraded_weapon_dict["my_id"]), {"FULL": upgraded_weapon_dict})
	if upgraded == null:
		return
	_on_item_meca_upgrade_selected(weapons[weapon_index].item, upgraded, player_index)


func _on_item_combine_button_pressed(weapon_data: WeaponData, player_index: int)->void :
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		if steam_connection.is_host():
			._on_item_combine_button_pressed(weapon_data, player_index)
			_bt_send_after_refocus(player_index)
		else:
			steam_connection.shop_combine_weapon(_string_for_weapon(weapon_data), false)
			_bt_close_own_popup()
	else:
		._on_item_combine_button_pressed(weapon_data, player_index)


func _client_shop_combine_weapon(weapon_string : String, _is_upgrade: bool, player_index : int) -> void:
	# Same as the discard path: vanilla _combine_weapon does remove_element(weapon_data) and
	# weapon_data.upgrades_into with no null check, so a name this side cannot resolve has to
	# be dropped here.
	var weapon_to_combine = _weapon_for_string(weapon_string, player_index)
	if weapon_to_combine == null:
		print("WARNING - shop combine for unresolvable weapon ", weapon_string, " p", player_index, "; dropping")
		return
	_on_item_combine_button_pressed(weapon_to_combine, player_index)


func _client_shop_lock_item(item_string : String, _wave_value: int, player_index: int) -> void:
	# A lock can race a reroll/shop-state echo: the named item may no longer exist on
	# this side (autoshop exposed it -- 36 Nil calls/run). Unresolvable = drop; the next
	# shop-state sync carries the authoritative lock set anyway.
	var locked_item = _shop_item_for_string(item_string, player_index)
	if locked_item != null:
		locked_item.change_lock_status(true)


func _client_shop_unlock_item(item_string : String, player_index : int) -> void:
	var unlocked_item = _shop_item_for_string(item_string, player_index)
	if unlocked_item != null:
		unlocked_item.change_lock_status(false)


func send_shop_state(changed_shop_player_indeces : Array = []) -> void:
	var result_dict : Dictionary = {}
	var abyssal_dlc = ProgressData.is_dlc_available("abyssal_terrors")

	var players_array = []
	var player_count: int = RunData.get_player_count()
	for player_index in player_count:
		var player_data = RunData.players_data[player_index]
		var player_dict = {}
		var shop_items = []
		for item in _shop_items[player_index]:
			var item_dict : Dictionary = {}

			item_dict["ID"] = item[0].my_id
			item_dict["WAVE_VALUE"] = item[1]

			if abyssal_dlc:
				if item[0].is_cursed:
					item_dict["CURSED"] = true
					item_dict["CURSE_FACTOR"] = _bt_curse_factor(item[0])
			_bt_add_full(item_dict, item[0])

			shop_items.push_back(item_dict)
		player_dict["SHOP_ITEMS"] = shop_items

		player_dict["EFFECTS"] = player_data._serialize_effects(player_data.effects)
		var active_sets = {}
		for set in player_data.active_sets:
			active_sets[set] = player_data.active_sets[set]
		player_dict["ACTIVE_SETS"] = active_sets

		var locked_items : Array = []
		for item in RunData.locked_shop_items[player_index]:
			var item_dict : Dictionary = {}
			item_dict["ID"] = item[0].my_id
			item_dict["WAVE_VALUE"] = item[1]
			locked_items.push_back(item_dict)
		player_dict["LOCKED_ITEMS"] = locked_items

		var weapons_array = []
		for weapon in RunData.get_player_weapons(player_index):
			weapons_array.push_back(_dictionary_for_weapon(weapon))
		player_dict["WEAPONS"] = weapons_array
		player_dict["GO_PRESSED"] = _player_pressed_go_button[player_index]

		var gear_container : PlayerGearContainer = _get_gear_container(player_index)
		var items_array = []
		for element in gear_container.items_container._elements.get_children():
			items_array.push_back(_dictionary_for_inventory_item(element))
#			print_debug("shop container has ", element.item.my_id)
		player_dict["ITEMS"] = items_array

		player_dict["GOLD"] = RunData.get_player_gold(player_index)
		# 1.2 second shop currency (meca upgrades, Primal Dread characters).
		player_dict["MECA_PARTS"] = RunData.get_player_meca_parts(player_index)
		# XP and level ride ONLY the unreliable wave-end snapshot (main.gd:490-491, 471) and have no
		# other reliable correction -- unlike gold/effects/items, which this shop packet already
		# re-syncs. Include them so a dropped wave-end snapshot can't leave the client showing a
		# stale xp bar / level through the whole shop. (UNVALIDATED 2026-09-04.)
		var current_xp = RunData.players_data[player_index].current_xp
		if current_xp != null:
			player_dict["CURRENT_XP"] = current_xp
		var next_level_xp = RunData.get_next_level_xp_needed(player_index)
		if next_level_xp != null:
			player_dict["NEXT_LEVEL_XP"] = next_level_xp
		var current_level = RunData.players_data[player_index].current_level
		if current_level != null:
			player_dict["CURRENT_LEVEL"] = current_level
		# Host-authoritative effective stats (base+temp+linked, i.e. what the host's own
		# panels show) so clients can display true stats for remote players out of combat.
		if steam_connection.is_host():
			var stats_dict = {}
			# A REMOTE player's effects dict can lack 3 DLC keys (chance_heal_on_gold,
			# pct_number_of_enemies, pct_enemy_speed -- per-slot init asymmetry), and
			# get_stat Nil-crashes on an absent key. Absent means default: send 0.
			var player_effects = RunData.get_player_effects(player_index)
			for stat_key in SYNCED_STAT_KEYS:
				var stat_hash = Keys.generate_hash(stat_key)
				stats_dict[stat_key] = Utils.get_stat(stat_hash, player_index) if player_effects.has(stat_hash) else 0.0
			player_dict["STATS"] = stats_dict
			if BT_VERBOSE:
				print("BTSTATS sent p%d max_hp=%d armor=%d luck=%d" % [player_index, stats_dict["stat_max_hp"], stats_dict["stat_armor"], stats_dict["stat_luck"]])
		player_dict["FOCUS"] = _focus_dictionary_for_player(player_index)

		player_dict["REROLL_PRICE"] = _reroll_price[player_index]
		player_dict["REROLL_DICSOUNT"] = _reroll_discount[player_index]
		player_dict["HAS_BONUS_FREE_REROLL"] = _has_bonus_free_reroll[player_index]
		# The host counts the free rerolls left (Dangerous Bunny...).
		player_dict["FREE_REROLLS"] = _free_rerolls[player_index]


		players_array.push_back(player_dict)

	result_dict["PLAYERS"] = players_array
	result_dict["CHANGED_PLAYERS"] = changed_shop_player_indeces

#	print_debug("sending shop state with dict ", result_dict)
	steam_connection.send_shop_update(result_dict)


# Host: the shop state after an action the host ran for a player (its own or a client's) goes out
# once, after the game's own refocus of that player's cursor has landed (Utils.focus_player_control
# assigns deferred), with the player in CHANGED_PLAYERS so its cursor follows. Actions of one frame
# share one broadcast. Armed through call_deferred so the next idle_frame comes after the
# deferred calls the action queued, whether it ran from input or from a network message.
var _bt_post_action_players := []

func _bt_send_after_refocus(player_index : int) -> void:
	if not _bt_post_action_players.has(player_index):
		_bt_post_action_players.push_back(player_index)
	if _bt_post_action_players.size() == 1:
		call_deferred("_bt_arm_post_action_flush")


func _bt_arm_post_action_flush() -> void:
	if not get_tree().is_connected("idle_frame", self, "_bt_flush_post_action_state"):
		var _e = get_tree().connect("idle_frame", self, "_bt_flush_post_action_state", [], Object.CONNECT_ONESHOT)


func _bt_flush_post_action_state() -> void:
	if _bt_post_action_players.empty():
		return
	var players := _bt_post_action_players
	_bt_post_action_players = []
	send_shop_state(players)


func _update_shop(shop_dictionary : Dictionary) -> void:
	if not shop_dictionary.has("PLAYERS"):
		print("WARNING - received shop update without PLAYERS element, ignoring; data:", shop_dictionary)
		return
	if steam_connection.is_host():
		print("WARNING - host shouldn't be updating for remote, returning; data:", shop_dictionary)
		return

#	print_debug("updating shop for dictionary - ", shop_dictionary)

	for player_index in shop_dictionary["PLAYERS"].size():
		var player_dict = shop_dictionary["PLAYERS"][player_index]

		var is_me = steam_connection.get_my_index() == player_index
		var can_update = not is_me or shop_dictionary["CHANGED_PLAYERS"].has(player_index)

		var go_pressed = player_dict["GO_PRESSED"]
		_player_pressed_go_button[player_index] = go_pressed
		var checkmark = _get_checkmark(player_index)
		if checkmark != null:
			if go_pressed:
				checkmark.show()
			else:
				checkmark.hide()

		if not can_update:
			# The host moves a seat's cursor itself after that seat's buys (the game's positional
			# refocus). When its view of my cursor differs from mine, send mine again.
			if is_me and player_dict.has("FOCUS") and to_json(player_dict["FOCUS"]) != to_json(_focus_dictionary_for_player(player_index)):
				_bt_last_sent_focus = ""
			continue

		if is_me:
			_bt_close_own_popup()
		Utils.get_focus_emulator(player_index)._clear_focused_control()
		_shop_items[player_index].clear()
		Utils.reset_stat_cache(player_index)
		var player_data = RunData.players_data[player_index]

		var reserilaized_effects = {}
		for key in player_dict["EFFECTS"]:
			reserilaized_effects[str(key)] = player_dict["EFFECTS"][key]
		player_data.effects = player_data._deserialize_effects(reserilaized_effects, {})

		player_data.active_sets.clear()
		var active_sets_dict = player_dict["ACTIVE_SETS"]
		for active_set in player_dict["ACTIVE_SETS"]:
			player_data.active_sets[active_set] = active_sets_dict[active_set]

		for shop_item_dict in player_dict["SHOP_ITEMS"]:
			# An unresolvable id yields [] now rather than [null, value]; pushing the hole
			# would reach set_shop_item(null, ..) which derefs item_data on its first line.
			var rebuilt_shop_item = _shop_item_for_dictionary(shop_item_dict)
			if not rebuilt_shop_item.empty():
				_shop_items[player_index].push_back(rebuilt_shop_item)

		var player_gear_container = _get_gear_container(player_index)

		RunData.players_data[player_index].weapons.clear()
		for weapon in player_dict["WEAPONS"]:
			var rebuilt_weapon = _weapon_for_dictionary(weapon)
			if rebuilt_weapon != null:
				RunData.players_data[player_index].weapons.push_back(rebuilt_weapon)
		player_gear_container.set_weapons_data(RunData.players_data[player_index].weapons)

		RunData.players_data[player_index].items.clear()
		for item in player_dict["ITEMS"]:
			for _i in item["NUMBER"]:
				var rebuilt_item = _inventory_item_for_dictionary(item)
				if rebuilt_item != null:
					RunData.players_data[player_index].items.push_back(rebuilt_item)
		player_gear_container.set_items_data(RunData.players_data[player_index].items)

		# The shop's limit labels ("0/3"), Fairy's bracketed values and every other
		# RunData.get_nb_item caller read RunData's per-run item caches, which vanilla only
		# invalidates from add_item/remove_item. A client replaces the whole inventory above,
		# so without this every count stays at whatever was cached when the client had nothing
		# -- i.e. 0 for everything. Clear first, THEN build the shop items, whose labels are
		# computed as they are created.
		_bt_reset_item_caches(player_index)
		_get_shop_items_container(player_index).set_shop_items(_shop_items[player_index])

		var focus = player_dict.get("FOCUS", null)
		if shop_dictionary["CHANGED_PLAYERS"].has(player_index):
			# The host moved this player's cursor itself (its refocus after that player's buy,
			# reroll or lock): its view is the newest.
			_bt_remote_focus.erase(player_index)
		if focus is Dictionary:
			# Deferred: set_shop_items queues the game's own (positional) refocus, which would
			# otherwise land after ours and leave this player's cursor on a different offer.
			call_deferred("_bt_refocus_rebuilt_panel", focus, player_index)
		else:
			print_debug("WARN - missing focus for player ", player_index, " ", player_dict)

		_reroll_price[player_index] = player_dict["REROLL_PRICE"]
		_reroll_discount[player_index] = player_dict["REROLL_DICSOUNT"]
		_has_bonus_free_reroll[player_index] = player_dict["HAS_BONUS_FREE_REROLL"]
		# The host counts the free rerolls left. A client's own count, read from its effects when
		# the shop opened, never went down, and set_reroll_button_price shows 0 while it is above 0.
		_free_rerolls[player_index] = player_dict["FREE_REROLLS"]
		set_reroll_button_price(player_index)

		var locked_items : Array = player_dict["LOCKED_ITEMS"]
		for item in _get_shop_items_container(player_index).get_children():
			if not item is ShopItem:
				continue

			var is_locked = false
			for locked_item in locked_items:
				if locked_item["ID"] == item.item_data.my_id:
					is_locked = true
					break

			if is_locked:
				item.lock_visually()
			else:
				item.unlock_visually()

		RunData.players_data[player_index].gold = player_dict["GOLD"]
		if player_dict.has("MECA_PARTS"):
			RunData.players_data[player_index].meca_parts = player_dict["MECA_PARTS"]
			RunData.emit_signal("meca_parts_changed", player_dict["MECA_PARTS"], player_index)
		_get_gold_label(player_index).update_value(RunData.players_data[player_index].gold)
		# Direct gold assignment skips gold_changed AND the local spend paths that
		# normally re-tint affordability, so the reroll button stayed dark (and shop
		# item prices mis-tinted) after the host echoed gold back. Refresh both.
		var reroll_btn = _get_reroll_button(player_index)
		if reroll_btn != null and reroll_btn.has_method("set_color_from_currency"):
			reroll_btn.set_color_from_currency(RunData.players_data[player_index].gold)
		var items_cont = _get_shop_items_container(player_index)
		if items_cont != null:
			for shop_it in items_cont._shop_items:
				if shop_it != null and is_instance_valid(shop_it) and shop_it.has_method("update_color"):
					shop_it.update_color()

		# Reliable xp/level backstop (see send side). .has() guard keeps compatibility with a host
		# that predates these fields; xp_added refreshes the client's xp bar / level display.
		var synced_xp = player_dict.get("CURRENT_XP")
		if synced_xp != null:
			var synced_run_data = RunData.players_data[player_index]
			synced_run_data.current_xp = synced_xp
			var synced_level = player_dict.get("CURRENT_LEVEL")
			if synced_level != null:
				synced_run_data.current_level = synced_level
			var synced_next_xp = player_dict.get("NEXT_LEVEL_XP")
			if synced_next_xp == null:
				synced_next_xp = RunData.get_next_level_xp_needed(player_index)
			RunData.emit_signal("xp_added", synced_xp, synced_next_xp, player_index)

		# Host-authoritative stats for ALL players (see send side): store on the Utils
		# extension, whose get_stat serves them to every stats panel. This includes our
		# OWN player: a client's local RunData never applies item effects (host does;
		# only gold/xp echo back), so the local view goes stale after every buy. The
		# overrides are cleared at round start so combat never reads frozen values.
		if player_dict.has("STATS") and not steam_connection.is_host():
			var remote_stats = {}
			for stat_key in player_dict["STATS"]:
				remote_stats[Keys.generate_hash(stat_key)] = player_dict["STATS"][stat_key]
			Utils.remote_player_stats[player_index] = remote_stats
			if BT_VERBOSE:
				print("BTSTATS stored p%d n=%d max_hp=%d armor=%d luck=%d" % [player_index, remote_stats.size(), Utils.get_stat(Keys.generate_hash("stat_max_hp"), player_index), Utils.get_stat(Keys.generate_hash("stat_armor"), player_index), Utils.get_stat(Keys.generate_hash("stat_luck"), player_index)])
			_update_stats(player_index)

		if waiting_to_start_shop:
			var go_button = _get_go_button(steam_connection.get_my_index())
			print("BTSHOPREADY wave=%d idx=%d ms=%d go_disabled=%s" % [RunData.current_wave, steam_connection.get_my_index(), OS.get_ticks_msec() - _bt_shop_enter_ms, go_button.disabled])
			go_button.disabled = false
		waiting_to_start_shop = false


# RunData's per-player item caches have no public invalidation hook (vanilla goes through
# _update_item_caches on every add/remove), and reset_run_caches() would clear all four slots,
# so clear this player's three caches directly.
func _bt_reset_item_caches(player_index : int) -> void:
	if RunData.items_nb_cache.size() > player_index:
		RunData.items_nb_cache[player_index].clear()
	if RunData.different_items_nb_cache.size() > player_index:
		RunData.different_items_nb_cache[player_index].clear()
	if RunData.duplicate_items_cache.size() > player_index:
		RunData.duplicate_items_cache[player_index] = null


func _dictionary_for_inventory_item(inventory_element : InventoryElement) -> Dictionary:
	var item_data : ItemData = inventory_element.item
	var item_dict = {
		"ID" : item_data.my_id,
		"NUMBER" : inventory_element.current_number,
	}

	var dlc = ProgressData.is_dlc_available("abyssal_terrors")
	if dlc:
		if item_data.is_cursed:
			item_dict["CURSED"] = true
			item_dict["CURSE_FACTOR"] = _bt_curse_factor(item_data)
	_bt_add_full(item_dict, item_data)
	return item_dict


# Another player's cursor moved (steam_connection send_shop_focus).
func _on_shop_focus_received(focus_dict : Dictionary, player_index : int) -> void:
	_bt_remote_focus[player_index] = focus_dict
	if not waiting_to_start_shop:
		_set_client_focus_for_player(focus_dict, player_index)


# A rebuilt panel gets its cursor back once the frame's packets are all in. The player's own
# newest message wins over the focus captured when the packet arrived: on a busy link several
# packets land per frame, and applying a captured focus over a newer move left the mirror on a
# control its owner had already left (often their GO).
func _bt_refocus_rebuilt_panel(focus_dict : Dictionary, player_index : int) -> void:
	_set_client_focus_for_player(_bt_remote_focus.get(player_index, focus_dict), player_index)


# Focus targets are addressed by content, never by position: the two sides' containers are built
# independently and a positional index drifts as soon as one differs. SHOP_ITEM, WEAPON and ITEM
# carry the element id plus OCC, its occurrence index among the same-id elements of that
# container. An empty dictionary means "no focus".
func _bt_focus_dict_for_control(control, player_index : int) -> Dictionary:
	if control == null or not is_instance_valid(control):
		return {}

	for shop_item in _bt_shop_item_nodes(player_index):
		if shop_item._button == control:
			return {
				"TYPE" : "SHOP_ITEM",
				"ID" : shop_item.item_data.my_id,
				"OCC" : _bt_shop_item_occurrence(shop_item),
			}

	var gear_container : PlayerGearContainer = _get_gear_container(player_index)
	var weapons : Array = gear_container.weapons_container._elements.get_children()
	var weapon_occurrence := _bt_inventory_occurrence(weapons, control)
	if weapon_occurrence >= 0:
		return {
			"TYPE" : "WEAPON",
			"ID" : control.item.my_id,
			"OCC" : weapon_occurrence,
		}

	var items : Array = gear_container.items_container._elements.get_children()
	var item_occurrence := _bt_inventory_occurrence(items, control)
	if item_occurrence >= 0:
		return {
			"TYPE" : "ITEM",
			"ID" : control.item.my_id,
			"OCC" : item_occurrence,
		}

	if control == _get_go_button(player_index):
		return {"TYPE" : "GO"}

	if control == _get_reroll_button(player_index):
		return {"TYPE" : "REROLL"}

	return {}


# Occurrence index of `element` among the elements of `elements` that hold the same item id, or
# -1 when it is not one of them.
func _bt_inventory_occurrence(elements : Array, element) -> int:
	if not elements.has(element) or element.item == null:
		return -1
	var item_id = element.item.my_id
	var occurrence := 0
	for other in elements:
		if other == element:
			break
		if other.item != null and other.item.my_id == item_id:
			occurrence += 1
	return occurrence


func _bt_find_inventory_element(elements : Array, item_id : String, occurrence : int):
	var seen := 0
	for element in elements:
		if element.item != null and element.item.my_id == item_id:
			if seen == occurrence:
				return element
			seen += 1
	return null


# The ShopItem nodes of a player's shop that currently offer an item, in container order. A
# bought (deactivated) slot keeps its old item_data, which differs between peers: it is no offer.
func _bt_shop_item_nodes(player_index : int) -> Array:
	var shop_items : Array = []
	for child in _get_shop_items_container(player_index).get_children():
		if child is ShopItem and child.item_data != null and child.active:
			shop_items.push_back(child)
	return shop_items


func _bt_shop_item_occurrence(shop_item : ShopItem) -> int:
	var occurrence := 0
	for sibling in shop_item.get_parent().get_children():
		if sibling == shop_item:
			break
		if sibling is ShopItem and sibling.item_data != null and sibling.active and sibling.item_data.my_id == shop_item.item_data.my_id:
			occurrence += 1
	return occurrence


func _bt_shop_item_by_id(item_id : String, occurrence : int, player_index : int, is_meca = null) -> ShopItem:
	var matches : Array = []
	for shop_item in _bt_shop_item_nodes(player_index):
		if shop_item.item_data.my_id == item_id:
			matches.push_back(shop_item)
	if matches.empty():
		return null

	var target : ShopItem = matches[occurrence] if occurrence >= 0 and occurrence < matches.size() else matches[0]
	if is_meca == null or target.item_data.is_meca == is_meca:
		return target
	for candidate in matches:
		if candidate.item_data.is_meca == is_meca:
			return candidate
	return target


func _bt_split_shop_item_string(shop_item_string : String) -> Array:
	var separator_at := shop_item_string.find_last(SHOP_ITEM_OCC_SEPARATOR)
	if separator_at < 0:
		return [shop_item_string, 0]
	return [shop_item_string.substr(0, separator_at), int(shop_item_string.substr(separator_at + 1))]


# Returns the focusable control a focus dictionary names, or null when this side has no such
# control (yet).
func _focus_inventory_item_for_dictionary(item_dict : Dictionary, player_index : int) -> Control:
	var gear_container : PlayerGearContainer = _get_gear_container(player_index)
	var item_id : String = str(item_dict.get("ID", ""))
	var occurrence : int = int(item_dict.get("OCC", 0))

	match item_dict.get("TYPE", ""):
		"WEAPON":
			return _bt_find_inventory_element(gear_container.weapons_container._elements.get_children(), item_id, occurrence)
		"ITEM":
			return _bt_find_inventory_element(gear_container.items_container._elements.get_children(), item_id, occurrence)
		"GO":
			return _get_go_button(player_index)
		"REROLL":
			return _get_reroll_button(player_index)
		"SHOP_ITEM":
			var shop_item := _bt_shop_item_by_id(item_id, occurrence, player_index)
			if shop_item != null:
				return shop_item._button
	return null


func _inventory_item_for_dictionary(item_dict : Dictionary) -> ItemData:
	var query_id = item_dict["ID"]

	var result
	for item in ItemService.items:
		if item.my_id == query_id:
			result = item.duplicate()

	for character in ItemService.characters:
		if character.my_id == query_id:
			result = character.duplicate()

	if result == null:
		# An id this side cannot resolve (a DLC the host has and we do not, a renamed item).
		# Returning null here used to reach `result.is_cursed = true` below and abort this
		# whole shop update mid-rebuild, leaving the panel half-populated -- which is a large
		# part of what the players describe as "a ton of visual errors" on the client.
		print("WARNING - shop update named an unknown item ", query_id, "; skipping it")
		return null

	if item_dict.has("FULL"):
		return _bt_rebuild_full(result, item_dict)
	result = _bt_apply_curse(result, item_dict)
	return result


func _dictionary_for_shop_item(shop_item : Array) -> Dictionary:
	return {
		"ID" : shop_item[0].my_id,
		"WAVE_VALUE": shop_item[1],
	}


func _shop_item_for_dictionary(shop_item_dict : Dictionary) -> Array:
	var item_element

	var query_id = shop_item_dict["ID"]
	for item in ItemService.items:
		if item.my_id == query_id:
			item_element = item.duplicate()
	for weapon in ItemService.weapons:
		if weapon.my_id == query_id:
			item_element = weapon.duplicate()

	if item_element == null:
		print("WARNING - shop update named an unknown shop item ", query_id, "; skipping it")
		return []

	if shop_item_dict.has("FULL"):
		item_element = _bt_rebuild_full(item_element, shop_item_dict)
	else:
		item_element = _bt_apply_curse(item_element, shop_item_dict)
	return [item_element, shop_item_dict["WAVE_VALUE"]]


# 1.2 meca and mutant items, and cursed ones, are rebuilt resources rather than catalogue
# entries: extra effects, two effect options to choose from, a meca rank, effects a mutation
# copied from another item or removed. An id cannot carry that, so for any such item the host
# also ships vanilla's own lossless save format (ItemParentData/WeaponData.serialize(), what a
# saved run is restored from) and the client merges it onto the catalogue copy. This also
# makes cursed items exact, closing the CURSE_FACTOR residual described below.
func _bt_add_full(item_dict : Dictionary, item_data) -> void:
	if item_data != null and (item_data.is_cursed or item_data.is_meca or item_data.is_mutant):
		item_dict["FULL"] = item_data.serialize()


func _bt_rebuild_full(catalogue_item, item_dict : Dictionary):
	if catalogue_item == null:
		return null
	var rebuilt = catalogue_item.duplicate()
	rebuilt.deserialize_and_merge(item_dict["FULL"])
	return rebuilt


# A cursed item is not a normal item with a flag set: the DLC's curse_item() boosts its stats
# by a randomised factor and returns a NEW resource. The wire used to carry only the boolean,
# so the client set is_cursed on a plain duplicate and showed an item marked cursed whose
# numbers were the uncursed ones -- exactly what the players reported ("shows as cursed but
# the stats don't change"). It is not cosmetic: the two sides then disagree about the item's
# real values.
#
# The factor cannot be re-derived, so the host sends it and the client reproduces the item
# with randomisation turned off -- which IS deterministic: _get_cursed_item_effect_modifier
# (dlc_1_data.gd:356) zeroes both of its random sources under that flag, random_modifier and
# wave_basis, leaving max(min_modifier, a fixed base). CURSE_FACTOR is read through .has(),
# so a host that predates it still produces the old flag-only behaviour rather than an error.
#
# What CURSE_FACTOR carries is not a number we derive: vanilla stores the same one on the item
# itself at dlc_1_data.gd:351, `new_item_data.curse_factor = max_effect_modifier`.
#
# DO NOT delete the max-over-effects loop in _bt_curse_factor as dead code. It reads
# effect.curse_factor, which curse_item never writes (dlc_1_data.gd:351 is the only
# curse_factor write in that file), so it looks redundant -- but vanilla's own _combine_weapon
# reads the same unset field the same way at ui/menus/shop/base_shop.gd:676-683 when it folds
# two cursed weapons -- and does it TWICE there, once per weapon being folded (:678 for the
# clicked one, :683 for the copy found to pair with it), so it is a consistent pattern rather
# than one incidental line. The field exists on Effect and could be authored in a .tres, so all
# three loops guard the same case. Ours mirrors vanilla deliberately.
#
# KNOWN RESIDUAL, flagged rather than hidden, and narrower than it first looks:
#   - The curse PENALTY reconstructs exactly. dlc_1_data.gd:344 computes it as
#     round(max(1, curse_per_item_value * item_data.value * (1.0 + max_effect_modifier))), and
#     the client has item_data.value and max_effect_modifier exactly.
#   - Only the per-effect BOOSTS can come out wrong. The host rolls a modifier per effect and
#     we send one maximum, so an item whose effects drew different modifiers is rebuilt with
#     all of them at that maximum: biased high, never low.
#   - And if the host's factor fell below the deterministic base, the client clamps up to the
#     base (:360 returns max(min_modifier, base)).
# Single-effect and uniform-modifier items reconstruct exactly. Closing the rest means sending
# the resulting stats and effects outright, a much larger wire change than a tooltip
# discrepancy justifies while the host already ships authoritative per-player STATS -- and
# audited: nothing client-side computes from these item objects (see BUGS-2026-10-10-RU.md).
#
# Note also that curse_item returns early on an already-cursed item (dlc_1_data.gd:50), so the
# old flag-only corruption was STICKY: once the client had set is_cursed on a plain duplicate,
# no later curse_item call could ever repair it. This path only ever receives a fresh copy.
func _bt_apply_curse(item_data, item_dict : Dictionary):
	if not item_dict.has("CURSED") or not item_dict["CURSED"]:
		return item_data
	if not ProgressData.is_dlc_available("abyssal_terrors"):
		return item_data
	var dlc = ItemService.get_dlc_data_by_id("abyssal_terrors")
	if dlc == null:
		return item_data
	if item_dict.has("CURSE_FACTOR") and dlc.has_method("curse_item"):
		var cursed = dlc.curse_item(item_data, 0, true, float(item_dict["CURSE_FACTOR"]))
		if cursed != null:
			return cursed
	item_data.is_cursed = true
	return item_data


# The curse factor the host rolled, so the client can rebuild the same cursed item rather
# than a plain one wearing the cursed flag.
func _bt_curse_factor(item_data) -> float:
	var factor : float = 0.0
	if item_data == null or not item_data.is_cursed:
		return factor
	factor = max(factor, item_data.curse_factor)
	for effect in item_data.effects:
		factor = max(factor, effect.curse_factor)
	return factor


func _dictionary_for_weapon(weapon_data : WeaponData) -> Dictionary:
	var weapon_dict = {
		"ID" : weapon_data.my_id
	}

	var dlc = ProgressData.is_dlc_available("abyssal_terrors")
	if dlc:
		if weapon_data.is_cursed:
			weapon_dict["CURSED"] = true
			weapon_dict["CURSE_FACTOR"] = _bt_curse_factor(weapon_data)
	_bt_add_full(weapon_dict, weapon_data)

	return weapon_dict


func _weapon_for_dictionary(weapon_dict : Dictionary) -> WeaponData:
	var query_id = weapon_dict["ID"]

	var result
	for weapon in ItemService.weapons:
		if weapon.my_id == query_id:
			result = weapon.duplicate()

	if result != null and weapon_dict.has("FULL"):
		return _bt_rebuild_full(result, weapon_dict)
	var dlc = ProgressData.is_dlc_available("abyssal_terrors")
	if dlc and result:
		if weapon_dict.has("CURSED") and weapon_dict["CURSED"]:
			result.is_cursed = true

	return result


func _string_for_weapon(weapon_data : WeaponData) -> String:
	if weapon_data == null:
		return ""
	return weapon_data.my_id


func _weapon_for_string(weapon_string : String, player_index : int) -> WeaponData:
	for element in _get_gear_container(player_index).weapons_container._elements.get_children():
		if _string_for_weapon(element.item) == weapon_string:
			return element.item
	return null


func _string_for_shop_item(shop_item : ShopItem) -> String:
	var occurrence := _bt_shop_item_occurrence(shop_item)
	if occurrence == 0:
		return shop_item.item_data.my_id
	return "%s%s%d" % [shop_item.item_data.my_id, SHOP_ITEM_OCC_SEPARATOR, occurrence]


# is_meca (1.2, when the sender knows it): a shop can offer the same item plain and meca'd;
# prefer the matching one, fall back to the item at that occurrence.
func _shop_item_for_string(shop_item_string : String, player_index : int, is_meca = null) -> ShopItem:
	var parts := _bt_split_shop_item_string(shop_item_string)
	return _bt_shop_item_by_id(parts[0], parts[1], player_index, is_meca)


func fill_shop_items(player_locked_items: Array, player_index: int, just_entered_shop: bool = false) -> void:
	if $"/root/BrotogetherOptions".in_multiplayer_game:
		if $"/root/SteamConnection".is_host():
			.fill_shop_items(player_locked_items, player_index, just_entered_shop)
	else:
		.fill_shop_items(player_locked_items, player_index, just_entered_shop)


# An empty dictionary means the player focuses nothing the other side tracks.
func _focus_dictionary_for_player(player_index : int) -> Dictionary:
	return _bt_focus_dict_for_control(Utils.get_focus_emulator(player_index).focused_control, player_index)


# Applies a focus dictionary to a player's emulator. An empty dictionary clears the highlight, except
# on the local player's own panel, which never ends without a cursor. A control this side cannot
# find yet is retried once next frame (containers are rebuilt in the same frame the dictionary
# arrives); a second miss asks the host for a fresh shop state.
func _set_client_focus_for_player(focus_dict : Dictionary, player_index : int, retry : bool = true) -> void:
	var is_me : bool = player_index == steam_connection.get_my_index()
	if focus_dict.empty():
		if is_me:
			_bt_focus_own_default()
		else:
			_bt_clear_focus(player_index)
		return

	var focus_control = _focus_inventory_item_for_dictionary(focus_dict, player_index)
	if focus_control != null and is_instance_valid(focus_control):
		_bt_move_focus(focus_control, player_index)
	elif retry:
		call_deferred("_set_client_focus_for_player", focus_dict, player_index, false)
	else:
		_bt_report_focus_miss(focus_dict, player_index)
		if is_me:
			_bt_focus_own_default()


# The local player's cursor must always be on something: FocusEmulator ignores every move while it
# has none, which left a gamepad dead until the mouse hovered a control. Vanilla's own fallback:
# an offer, else reroll, else GO (base_shop _get_default_focus_control).
func _bt_focus_own_default() -> void:
	var me : int = steam_connection.get_my_index()
	_bt_move_focus(_get_default_focus_control(me), me)


# A client only sends its combine / recycle / meca upgrade, so the part of those vanilla handlers
# that ends the popup on the machine that acts (base_shop reset_focus, coop_shop dim) never ran:
# do it here, and bring a cursor left inside the now hidden popup back to the panel. Also run
# before the host rebuilds this player's panel, since an open popup then points at a replaced weapon.
func _bt_close_own_popup() -> void:
	var me : int = steam_connection.get_my_index()
	var cont = _get_coop_player_container(me)
	_popup_manager.reset_focus(me)
	cont.on_hide_focused_inventory_popup()
	var focused = Utils.get_focus_emulator(me).focused_control
	if focused == null or not is_instance_valid(focused) or cont.item_popup.is_a_parent_of(focused):
		_bt_focus_own_default()


func _bt_move_focus(control : Control, player_index : int) -> void:
	var emulator = Utils.get_focus_emulator(player_index)
	if player_index == steam_connection.get_my_index():
		emulator.focused_control = control
	else:
		emulator.bt_set_remote_focus(control)


func _bt_clear_focus(player_index : int) -> void:
	var emulator = Utils.get_focus_emulator(player_index)
	if emulator.focused_control != null:
		emulator.focused_control = null


# A focus dictionary names a control this side does not have. The host asks the sender's panel to
# be resent. A client asks for a refresh of the other panels only (another player's cursor reached
# us before the host's state with its new offers; _bt_remote_focus puts it back on the rebuild);
# its own panel is refreshed only when its own cursor missed.
func _bt_report_focus_miss(focus_dict : Dictionary, player_index : int) -> void:
	var now := OS.get_ticks_msec()
	if now - _bt_last_miss_log_ms >= RESYNC_INTERVAL_MS:
		_bt_last_miss_log_ms = now
		var offers := []
		for shop_item in _bt_shop_item_nodes(player_index):
			offers.push_back(shop_item.item_data.my_id)
		print("BTSHOP focus-miss p", player_index, " ", focus_dict, " offers here=", offers)

	if steam_connection.is_host():
		if not waiting_to_start_shop:
			_bt_serve_resync(player_index, true)
		return
	var own : bool = player_index == steam_connection.get_my_index()
	if now - _bt_last_resync_request_ms >= RESYNC_INTERVAL_MS:
		_bt_last_resync_request_ms = now
		steam_connection.send_message(SteamConnectionScript.MessageType.MESSAGE_TYPE_SHOP_RESYNC_REQUEST, {"OWN": own}, 0)


# Every frame: when the local player's cursor lands somewhere new, tell the others. This is the
# only sender of the local cursor: it also sees the moves no focus signal reports (reroll and GO,
# the game's deferred refocus after a buy).
func _check_for_focus_change() -> void:
	if waiting_to_start_shop:
		return
	var player_index : int = steam_connection.get_my_index()
	var focus_dict := _focus_dictionary_for_player(player_index)
	var focus_key := to_json(focus_dict)
	if focus_key == _bt_last_sent_focus:
		return
	_bt_last_sent_focus = focus_key
	steam_connection.send_shop_focus(focus_dict)


func _client_shop_reroll(player_index : int) -> void:
	_on_RerollButton_pressed(player_index)


func _on_RerollButton_pressed(player_index: int)->void :
	# This is the exploit: before the first shop packet _reroll_price is 0, so the reroll was free.
	if _bt_client_shop_not_ready():
		return
	if in_multiplayer_game:
		if steam_connection.is_host():
			._on_RerollButton_pressed(player_index)
			_bt_send_after_refocus(player_index)
		else:
			steam_connection.shop_reroll()
	else:
		._on_RerollButton_pressed( player_index)


# A member left while in the shop: if everyone still here already pressed GO, the host moves on.
func _on_player_left_run(_player_index : int) -> void:
	if not in_multiplayer_game or not steam_connection.is_host() or get_tree().paused:
		return
	var _left := _bt_leave_if_everyone_ready()


# An item popup is not part of the carousel pages, so paging a panel to a stats page left that
# player's popup floating over the stats -- and in multiplayer every other player's focus is
# mirrored onto their shop items, so their popups kept showing too. Hide the item popup of any
# panel that is not on its shop page (checked every frame, and right after a shop item gains
# focus so a mirrored focus change never flashes one up).
func _bt_hide_offpage_popups() -> void:
	for pi in RunData.get_player_count():
		_bt_hide_offpage_popup(pi)


func _bt_hide_offpage_popup(player_index: int) -> void:
	var cont = _get_coop_player_container(player_index)
	if cont == null or not is_instance_valid(cont) or not is_instance_valid(cont.carousel):
		return
	if cont.carousel.index == 0:
		return
	var popup = cont.item_popup
	if popup == null or not is_instance_valid(popup) or not popup.visible:
		return
	if popup._focused:
		# A popup with buttons (combine / discard) is mid-interaction: hide it visually only, so
		# its owner's focus state stays intact and their cancel still closes it normally.
		popup.visible = false
		cont._popup_dim_screen.visible = false
	else:
		popup.hide()


# --- Mid-run reconnect (steam_connection.gd "Mid-run reconnect") ----------------------------

# Host: what a rejoining client needs to know about this scene (merged into RESYNC). The shop
# state itself travels separately, pulled by the client through SHOP_RESYNC_REQUEST.
func bt_resync_info() -> Dictionary:
	return {"SCENE": "shop"}


# Client after a RESYNC: request the host's shop state until it arrives (_update_shop clears
# waiting_to_start_shop). The host throttles to one answer per second per player.
func _bt_rejoin_pull_tick(pull_timer : Timer) -> void:
	if not waiting_to_start_shop:
		pull_timer.stop()
		return
	steam_connection.send_message(SteamConnectionScript.MessageType.MESSAGE_TYPE_SHOP_RESYNC_REQUEST, {}, 0)
