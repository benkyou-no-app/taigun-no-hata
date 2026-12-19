extends SceneTree
## 配布版を作る: Godot本体を名前を変えてコピーし、同じ名前の .pck にゲームを詰める。
## 使い方: Godot_v4.8-stable_win64_console.exe --headless --path . --script tools/pack.gd -- <出力先> <配布に使うGodot本体>

const NAME := "TaigunNoHata"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0]
	DirAccess.make_dir_recursive_absolute(out)
	var pck := PCKPacker.new()
	var err := pck.pck_start(out.path_join(NAME + ".pck"))
	for f in DirAccess.get_files_at("res://"):
		if err == OK and (f.get_extension() in ["gd", "tscn", "gdshader"] or f == "project.godot"):
			err = pck.add_file("res://" + f, ProjectSettings.globalize_path("res://" + f))
	if err == OK:
		err = pck.flush()
	if err == OK:
		err = DirAccess.copy_absolute(args[1], out.path_join(NAME + ".exe"))
	# エンジン(MITライセンス)を配るときは著作権表示を付ける
	var lic := FileAccess.open(out.path_join("Godot-LICENSE.txt"), FileAccess.WRITE)
	lic.store_string("This game runs on Godot Engine.\n\n" + Engine.get_license_text() + "\n\n")
	for info: Dictionary in Engine.get_copyright_info():
		lic.store_string("== %s ==\n" % info["name"])
		for part: Dictionary in info["parts"]:
			lic.store_string("%s\nLicense: %s\n" % ["\n".join(part["copyright"]), part["license"]])
	var texts := Engine.get_license_info()
	for key: String in texts:
		lic.store_string("\n===== %s =====\n%s\n" % [key, texts[key]])
	lic.close()
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://遊び方.txt"), out.path_join("遊び方.txt"))
	print("PACK: %s" % error_string(err))
	quit(0 if err == OK else 1)
