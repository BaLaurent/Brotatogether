extends "res://addons/mod_loader/mod_loader.gd"
# Brotatogether Relay loader. The Steam build of Brotato only loads mods from subscribed
# Workshop items. override.cfg (next to the game executable) swaps the ModLoader autoload for
# this script, which lives in the game's user dir (user://) because res:// cannot reach loose
# files. It also loads every zip in <game dir>/mods, and those win over Workshop copies.


func _load_mod_zips() -> Dictionary:
	var zip_data: Dictionary = ._load_mod_zips()
	if ModLoaderStore.ml_options.steam_workshop_enabled:
		zip_data.merge(_ModLoaderFile.load_zips_in_folder(_ModLoaderPath.get_path_to_mods()), true)
	return zip_data
