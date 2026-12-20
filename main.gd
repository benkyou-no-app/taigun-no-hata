extends Node2D
## メニュー、入力、ゲームの進行。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")
const Ai := preload("res://ai.gd")
const Art := preload("res://art.gd")
const View := preload("res://view.gd")
const Hud := preload("res://hud.gd")
const Sound := preload("res://sound.gd")
const Waves := preload("res://waves.gd")
const Net := preload("res://net.gd")
const Lockstep := preload("res://lockstep.gd")

const NET_VERSION := 5  # ルールや命令を変えたら増やす

var my := 0              # 自分の陣営 (0=蒼, 1=紅)
var online: Lockstep
var _net_lost := false

var save_path := "user://save.dat"

var sim: Sim
var ais: Array = []        # コンピューターの国
var waves: Waves
var _wall_from := Vector2i(-1, -1)
var art: Art
var view: View
var hud: Hud
var cam: Camera2D
var sound: Sound
var speed := 1.0
var paused := false
var groups := {}

var _menu: CanvasLayer
var _acc := 0.0
var _drag_from := Vector2.INF
var _order_from := Vector2.INF
var _build_type := -1
var _attack_move := false
var _idle_next := 0
var _esc_at := -10000
var _over_shown := false
var _difficulty := 1
var _peace := 0
var _resources := 1
var _countries := 0        # メニューの「国の数」(0なら2国)

var touch := false       # 指で操作している
var many := false        # 「まとめて」ボタン(Shiftと同じ)
var endless := false     # 「無限訓練」ボタン(Ctrlと同じ)
var box_mode := false    # 指でなぞって範囲選択する
var _touches := {}       # 指の番号 -> 画面上の位置
var _tap_from := Vector2.ZERO
var _tap_moved := false
var _turn_note: CanvasLayer


func difficulty() -> int:
	return _difficulty


func _ready() -> void:
	sound = Sound.new()
	add_child(sound)
	art = Art.new()
	art.build_atlas()
	cam = Camera2D.new()
	add_child(cam)
	var args := OS.get_cmdline_user_args()
	if args.has("--test") or args.has("--shot") or args.has("--nettest"):
		var t: Node = load("res://test.gd").new()
		t.game = self
		add_child(t)
	else:
		if OS.has_feature("web_android") or OS.has_feature("web_ios") or OS.has_feature("mobile"):
			_enable_touch()
		sound.start_music()
		show_menu()


## 指で操作する端末では、ボタンと文字を大きくする
func _enable_touch() -> void:
	touch = true
	get_window().content_scale_factor = 1.25
	if hud != null:
		hud.queue_free()
		hud = Hud.new()
		add_child(hud)
		hud.setup(self)


func _input(e: InputEvent) -> void:
	if e is InputEventScreenTouch and e.pressed and not touch:
		_enable_touch()


# ───────────── メニュー ─────────────

func show_menu() -> void:
	_end_game()
	_menu = CanvasLayer.new()
	add_child(_menu)
	var bg: Node2D = load("res://menu_bg.gd").new()
	bg.setup(art)
	_menu.add_child(bg)
	var root := ColorRect.new()
	root.color = Color(0.05, 0.04, 0.02, 0.25)
	root.theme = Hud.make_theme()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(root)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.custom_minimum_size = Vector2(460, 0)
	var frame := PanelContainer.new()
	center.add_child(frame)
	frame.add_child(box)
	var title := Label.new()
	title.text = "大軍の旗"
	title.add_theme_font_size_override("font_size", 44 if touch else 64)
	title.add_theme_color_override("font_color", Color(0.96, 0.85, 0.5))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_outline_color", Color(0.25, 0.1, 0.03))
	title.add_theme_constant_override("outline_size", 14)
	box.add_child(title)
	var sub := Label.new()
	sub.text = "数千の兵がぶつかる歴史風リアルタイム戦略"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)
	_option(box, "国の数", ["2 (敵は1国)", "3 (敵は2国)", "4 (敵は3国)"], _countries, func(i: int) -> void: _countries = i)
	_option(box, "敵の強さ", ["やさしい", "ふつう", "つよい"], _difficulty, func(i: int) -> void: _difficulty = i)
	_option(box, "平和時間", ["5分", "10分", "20分"], _peace, func(i: int) -> void: _peace = i)
	_option(box, "初期資源", ["少ない", "ふつう", "多い"], _resources, func(i: int) -> void: _resources = i)
	# スマホは画面が低いので、ボタンを2列に並べる
	var buttons := GridContainer.new()
	buttons.columns = 2 if touch else 1
	box.add_child(buttons)
	for item: Array in [["国づくりをして戦う", func() -> void: start_campaign()],
			["防衛戦 (10の波をしのぐ)", func() -> void: start_defense()],
			["つづきから (保存した戦い)", load_game],
			["オンライン対戦 (2〜4人)", show_lobby],
			["大会戦 (3000人)", func() -> void: start_battle(1500)],
			["大会戦・軽量版 (1200人)", func() -> void: start_battle(600)],
			["終了", func() -> void: get_tree().quit()]]:
		if item[0] == "終了" and OS.has_feature("web"):
			continue
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(0, 48 if touch else 40)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = item[0].begins_with("つづき") and not FileAccess.file_exists(save_path)
		b.pressed.connect(item[1])
		buttons.add_child(b)


func _option(box: VBoxContainer, label: String, items: Array, current: int, changed: Callable) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(130, 0)
	row.add_child(l)
	var o := OptionButton.new()
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s: String in items:
		o.add_item(s)
	o.selected = current
	o.item_selected.connect(changed)
	row.add_child(o)
	box.add_child(row)


func _end_game() -> void:
	for n: Node in [view, hud, _menu]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	view = null
	hud = null
	_menu = null
	sim = null
	ais.clear()
	waves = null
	_wall_from = Vector2i(-1, -1)
	groups.clear()
	paused = false
	speed = 1.0
	if online != null:
		online.net.close()
	online = null
	my = 0
	_net_lost = false
	_build_type = -1
	_attack_move = false
	box_mode = false
	many = false
	endless = false
	_touches.clear()
	_over_shown = false
	_drag_from = Vector2.INF
	_order_from = Vector2.INF
	_acc = 0.0


func peace_seconds() -> float:
	return [300.0, 600.0, 1200.0][_peace]


func start_resources() -> int:
	return [500, 1500, 5000][_resources]


func show_lobby() -> void:
	_end_game()
	var lobby: CanvasLayer = load("res://lobby.gd").new()
	lobby.game = self
	_menu = lobby
	add_child(lobby)


func start_online(config: Dictionary, net: Net) -> void:
	_end_game()
	my = config["you"]
	var players: int = config["players"]   # 人の数
	var teams: int = config["teams"]       # コンピューターも入れた国の数
	sim = Sim.new()
	if config["mode"] == 0:
		sim.peace = config["peace"]
		sim.setup_campaign(config["seed"], config["res"], teams)
		_start_view(sim.world.center(sim.world.starts[my].x, sim.world.starts[my].y), 1.0)
	else:
		sim.setup_battle(config["seed"], 600 if teams == 2 else 350, teams)
		var mid := Vector2.ZERO
		var mine := sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == my)
		for u: Sim.Unit in mine:
			mid += u.pos
		_start_view(mid / maxi(1, mine.size()), 0.6)
	online = Lockstep.new()
	online.setup(sim, net, my, players)
	online.bots = make_ais(range(players, teams), config["level"], config["mode"] == 1)
	hud.say("対戦開始！ あなたは%sです" % Defs.TEAM_NAMES[my], 6.0)


## 命令を出す。対戦中は相手と一緒に少し後で実行する
func issue(cmd: Array) -> int:
	if online != null:
		online.issue(cmd)
		return 1
	return sim.apply(my, cmd)


func _ids(list: Array) -> Array:
	return list.map(func(u: Sim.Unit) -> int: return u.id)


func start_campaign(seed_value := -1) -> void:
	_end_game()
	sim = Sim.new()
	sim.peace = peace_seconds()
	sim.setup_campaign(seed_value if seed_value >= 0 else randi(), start_resources(), _countries + 2)
	ais = make_ais(range(1, sim.teams), _difficulty, false)
	_start_view(sim.world.center(sim.world.starts[0].x, sim.world.starts[0].y), 1.0)
	hud.say("農民を働かせて国を作ろう  (%sで説明)" % ("「説明」ボタン" if touch else "F1"), 6.0)


func start_defense(seed_value := -1) -> void:
	_end_game()
	sim = Sim.new()
	sim.peace = 0.0
	sim.setup_campaign(seed_value if seed_value >= 0 else randi(), [1000, 2500, 6000][_resources])
	waves = Waves.new()
	waves.setup(sim, _difficulty)
	_start_view(sim.world.center(sim.world.starts[0].x, sim.world.starts[0].y), 1.0)
	hud.say("3分後に敵が来る。城壁 [R] と兵で町の中心を守れ！", 8.0)


func make_ais(teams: Array, level: int, battle: bool) -> Array:
	return make_ais_for(sim, teams, level, battle)


func make_ais_for(world_sim: Sim, teams: Array, level: int, battle: bool) -> Array:
	var made: Array = []
	for t: int in teams:
		var a := Ai.new()
		a.setup(world_sim, t, level)
		a.battle = battle
		made.append(a)
	return made


func save_game() -> void:
	if sim == null:
		return
	if online != null:
		hud.say("対戦中は保存できません", 2.0)
		return
	var data := {"sim": sim.to_data(), "cam": cam.position, "zoom": cam.zoom.x, "difficulty": _difficulty}
	data["ais"] = ais.map(func(a: Ai) -> Dictionary: return a.save())
	if waves != null:
		data["waves"] = {"level": waves.level, "wave": waves.wave, "next": waves.next_time}
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		hud.say("保存できませんでした", 2.0)
		return
	f.store_var(data)
	hud.say("保存しました", 2.0)


func load_game() -> void:
	if online != null:
		hud.say("対戦中は読み込めません", 2.0)
		return
	var f := FileAccess.open(save_path, FileAccess.READ)
	if f == null:
		if hud != null:
			hud.say("保存したデータがありません", 2.0)
		return
	var data: Variant = f.get_var()
	if not data is Dictionary or not data.has("sim"):
		return
	_end_game()
	sim = Sim.new()
	sim.from_data(data["sim"])
	_difficulty = data["difficulty"]
	var saved: Array = data.get("ais", [])
	if data.has("ai"):  # 前の版の保存
		saved = [data["ai"].merged({"team": 1, "battle": false})]
	elif data.get("battle", false):
		saved = [{"team": 1, "level": _difficulty, "battle": true, "wave": 0, "next": 0.0, "attackers": []}]
	for d: Dictionary in saved:
		var a: Ai = make_ais([d["team"]], d["level"], d["battle"])[0]
		a.load(d)
		ais.append(a)
	if data.has("waves"):
		var d: Dictionary = data["waves"]
		waves = Waves.new()
		waves.setup(sim, d["level"])
		waves.wave = d["wave"]
		waves.next_time = d["next"]
	_start_view(data["cam"], data["zoom"])
	paused = true
	hud.say("読み込みました。%sで再開" % ("「停止/再開」ボタン" if touch else "Space"), 5.0)


func start_battle(per_side: int, seed_value := -1) -> void:
	_end_game()
	sim = Sim.new()
	# 総人数は同じまま、国の数で分ける
	sim.setup_battle(seed_value if seed_value >= 0 else randi(), per_side * 2 / (_countries + 2), _countries + 2)
	ais = make_ais(range(1, sim.teams), _difficulty, true)
	_start_view(Vector2.ONE * World.SIZE * 0.5, 0.6)
	paused = seed_value < 0
	hud.say("%sで開戦。青があなたの軍だ" % ("「停止/再開」ボタン" if touch else "Space") if paused else "", 8.0)


func _start_view(at: Vector2, zoom: float) -> void:
	view = View.new()
	add_child(view)
	view.setup(sim, art, cam)
	cam.position = at
	cam.zoom = Vector2(zoom, zoom)
	cam.make_current()
	hud = Hud.new()
	add_child(hud)
	hud.setup(self)


# ───────────── 進行 ─────────────

## スマホを縦に持っていたら、横向きをお願いする
func _update_turn_note() -> void:
	var size := get_window().size
	var tall := touch and size.y > size.x
	if tall and _turn_note == null:
		_turn_note = CanvasLayer.new()
		_turn_note.layer = 10
		add_child(_turn_note)
		var back := ColorRect.new()
		back.color = Color(0.08, 0.05, 0.03)
		back.set_anchors_preset(Control.PRESET_FULL_RECT)
		_turn_note.add_child(back)
		var label := Label.new()
		label.text = "画面を横向きにしてください"
		label.add_theme_font_size_override("font_size", 40)
		label.set_anchors_preset(Control.PRESET_FULL_RECT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		back.add_child(label)
	if _turn_note != null:
		_turn_note.visible = tall

func _process(delta: float) -> void:
	_update_turn_note()
	if sim == null:
		return
	delta = minf(delta, 0.1)
	_scroll(delta)
	_prune_selection()
	if online != null:
		_online_step(delta)
	elif not paused:
		_acc += delta * speed
		var n := 0
		while _acc >= Sim.DT and n < 6:
			sim.step()
			for a: Ai in ais:
				a.update(Sim.DT)
			if waves != null:
				waves.update(Sim.DT)
			_acc -= Sim.DT
			n += 1
		if n >= 6:
			_acc = 0.0  # 重いときはゲームを遅くする
	_events()
	view.handle_events(0.0 if paused else delta * speed)
	sim.events.clear()
	view.alpha = online.alpha() if online != null else clampf(_acc / Sim.DT, 0.0, 1.0)
	_update_ghost()
	view.refresh()
	hud.update(delta)
	# 一人で遊ぶときは、自分の国が滅んだらそこで終わり
	var beaten: bool = online == null and sim.out[my]
	if (sim.winner >= 0 or beaten) and not _over_shown:
		_over_shown = true
		sound.play("horn")
		hud.say("", 0.0)
		hud.show_result(sim.winner == my)


func _online_step(delta: float) -> void:
	online.update(delta)
	paused = sim.paused
	if online.synced:
		# 状態を入れ直したので、古い参照を捨てて地面を描き直す
		online.synced = false
		view.selection.clear()
		view.sel_building = null
		groups.clear()
		art.update_ground(sim.world, 0, 0, World.N, World.N)
	while not online.newly_left.is_empty():
		hud.say("%sの人が抜けました" % Defs.TEAM_NAMES[online.newly_left.pop_front()], 5.0)
	if online.net.state != "connected":
		if not _net_lost and sim.winner < 0:
			_net_lost = true
			hud.say("相手との接続が切れました  (「メニュー」で戻る)", 9999.0)
	elif online.waiting > 1.0:
		hud.say("相手を待っています…", 0.3)



func _events() -> void:
	var r := view.view_rect()
	for e: Array in sim.events:
		match e[0]:
			"musket", "cannon", "boom", "clash":
				if r.grow(300.0).has_point(e[1]):
					sound.play(e[0], -12.0 if e[0] == "musket" or e[0] == "clash" else -4.0, 60 if e[0] == "musket" else 120)
			"capture":
				if e[2] != my:
					hud.say("農民か大砲が敵に奪われた！")
			"out" when sim.teams > 2 and sim.winner < 0:
				hud.say("あなたの国は滅んだ。このまま観戦できます" if e[1] == my else "%sが滅んだ" % Defs.TEAM_NAMES[e[1]], 6.0)
			"warn" when e.size() < 3 or e[2] == my:
				hud.say(e[1], 5.0)
				sound.play("horn")


func _scroll(delta: float) -> void:
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT) or (Input.is_key_pressed(KEY_A) and view.selection.is_empty()):
		dir.x -= 1
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D):
		dir.x += 1
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W):
		dir.y -= 1
	if Input.is_key_pressed(KEY_DOWN) or (Input.is_key_pressed(KEY_S) and view.selection.is_empty()):
		dir.y += 1
	if not touch and DisplayServer.window_is_focused() and _drag_from == Vector2.INF:
		var m := get_viewport().get_mouse_position()
		var s := get_viewport_rect().size
		if m.x >= 0 and m.y >= 0 and m.x <= s.x and m.y <= s.y:
			if m.x < 6:
				dir.x -= 1
			elif m.x > s.x - 6:
				dir.x += 1
			if m.y < 6:
				dir.y -= 1
			elif m.y > s.y - 6:
				dir.y += 1
	cam.position += dir * 900.0 * delta / cam.zoom.x
	cam.position = cam.position.clamp(Vector2.ZERO, Vector2.ONE * World.SIZE)


func _prune_selection() -> void:
	for u: Sim.Unit in view.selection.keys():
		if u.dead or u.hidden or u.team != my:
			view.selection.erase(u)
	if view.sel_building != null and view.sel_building.dead:
		view.sel_building = null


# ───────────── 入力 ─────────────

func _unhandled_input(e: InputEvent) -> void:
	if sim == null:
		return
	if e is InputEventScreenTouch or e is InputEventScreenDrag:
		_touch(e)
	elif touch and e is InputEventMouse and e.device == InputEvent.DEVICE_ID_EMULATION:
		return  # 指の操作は上で処理するので、まねたマウス操作は使わない
	elif e is InputEventMouseButton:
		_mouse_button(e)
	elif e is InputEventMouseMotion:
		var p := _to_world(e.position)
		if _drag_from != Vector2.INF:
			view.drag_rect = Rect2(_drag_from, p - _drag_from).abs()
		if _order_from != Vector2.INF:
			view.arrow = [_order_from, p]
	elif e is InputEventKey and e.pressed and not e.echo:
		_key(e)


func _to_world(screen: Vector2) -> Vector2:
	return get_canvas_transform().affine_inverse() * screen


func _mouse_button(e: InputEventMouseButton) -> void:
	var p := _to_world(e.position)
	if e.button_index == MOUSE_BUTTON_WHEEL_UP and e.pressed:
		_zoom(1.15, p)
	elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN and e.pressed:
		_zoom(1.0 / 1.15, p)
	elif e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			if _build_type == Defs.WALL:
				_wall_from = sim.world.tile_of(p)
			elif _build_type >= 0:
				_place(p, e.shift_pressed)
			elif _attack_move:
				_attack_move = false
				issue(["move", _ids(view.selection.keys()), p, Vector2.ZERO, true, -1])
				view.markers.append([p, 0.6, Color(1, 0.4, 0.3)])
				sound.play("order")
			elif e.double_click:
				_select_same(p)
			else:
				_drag_from = p
		elif _wall_from.x >= 0:
			if _build_type == Defs.WALL:
				place_wall(_wall_from, sim.world.tile_of(p))
				if not e.shift_pressed:
					_build_type = -1
			_wall_from = Vector2i(-1, -1)
		elif _drag_from != Vector2.INF:
			_select(Rect2(_drag_from, p - _drag_from).abs(), e.shift_pressed)
			_drag_from = Vector2.INF
			view.drag_rect = Rect2()
	elif e.button_index == MOUSE_BUTTON_RIGHT:
		if e.pressed:
			if _build_type >= 0 or _attack_move:
				_build_type = -1
				_attack_move = false
			else:
				_order_from = p
		elif _order_from != Vector2.INF:
			var facing := Vector2.ZERO
			if _order_from.distance_to(p) > 40.0 / cam.zoom.x:
				facing = (p - _order_from).normalized()
			command_at(_order_from, facing)
			_order_from = Vector2.INF
			view.arrow = []


# ───────────── 指の操作 ─────────────
# 1本指: タップで選択・命令、なぞると画面移動(範囲選択中は枠)。2本指: 拡大縮小と移動

func _touch(e: InputEvent) -> void:
	if e is InputEventScreenTouch:
		if e.pressed:
			_touches[e.index] = e.position
			if _touches.size() == 1:
				_tap_from = e.position
				_tap_moved = false
				if _build_type == Defs.WALL:
					_wall_from = sim.world.tile_of(_to_world(e.position))
				elif box_mode:
					_drag_from = _to_world(e.position)
			else:
				_tap_moved = true
				_wall_from = Vector2i(-1, -1)
				_drag_from = Vector2.INF
				view.drag_rect = Rect2()
		elif _touches.has(e.index):
			if _touches.size() == 1:
				_touch_end(_to_world(e.position))
			_touches.erase(e.index)
	elif _touches.has(e.index):
		var before: Vector2 = _touches[e.index]
		_touches[e.index] = e.position
		if _touches.size() == 1:
			if e.position.distance_to(_tap_from) > 16.0:
				_tap_moved = true
			if _wall_from.x >= 0:
				return
			if _drag_from != Vector2.INF:
				view.drag_rect = Rect2(_drag_from, _to_world(e.position) - _drag_from).abs()
			elif _tap_moved:
				cam.position -= (e.position - before) / cam.zoom.x
		else:
			for k: int in _touches:
				if k == e.index:
					continue
				var other: Vector2 = _touches[k]
				var mid: Vector2 = (e.position + other) * 0.5
				cam.position -= (mid - (before + other) * 0.5) / cam.zoom.x
				var old := before.distance_to(other)
				if old > 10.0:
					_zoom(e.position.distance_to(other) / old, _to_world(mid))
				break


func _touch_end(p: Vector2) -> void:
	if _wall_from.x >= 0:
		place_wall(_wall_from, sim.world.tile_of(p))
		_build_type = -1
		_wall_from = Vector2i(-1, -1)
	elif _drag_from != Vector2.INF and _tap_moved:
		_select(Rect2(_drag_from, p - _drag_from).abs(), false)
		box_mode = false
	elif not _tap_moved:
		_tap(p)
	_drag_from = Vector2.INF
	view.drag_rect = Rect2()


## タップ: 味方の兵なら選ぶ(もう一度で同じ兵種)。選んでいる時は、そこへの命令
func _tap(p: Vector2) -> void:
	if _build_type >= 0:
		_place(p, false)
		return
	if _attack_move:
		_attack_move = false
		issue(["move", _ids(view.selection.keys()), p, Vector2.ZERO, true, -1])
		view.markers.append([p, 0.6, Color(1, 0.4, 0.3)])
		return
	var own := unit_at(p, my)
	if own != null:
		if view.selection.size() == 1 and view.selection.has(own):
			_select_same(p)
		else:
			view.selection.clear()
			view.sel_building = null
			view.selection[own] = true
		return
	var b := building_at(p)
	var has_peasant := view.selection.keys().any(func(u: Sim.Unit) -> bool: return u.type == Defs.PEASANT)
	if b != null and (view.selection.is_empty() or (b.team == my and not has_peasant)):
		view.selection.clear()
		view.sel_building = b
	elif not view.selection.is_empty() or view.sel_building != null:
		command_at(p)


# ───────────── 画面のボタン ─────────────

func toggle_pause() -> void:
	if online != null:
		issue(["pause"])
	else:
		paused = not paused
		if not paused:
			hud.say("", 0.0)


func change_speed(d: float) -> void:
	speed = 1.0 if online != null else clampf(speed + d, 0.5, 3.0)


## 音あり → 音楽なし → 全部なし の順に切り替える
func cycle_sound() -> void:
	if sound.muted:
		sound.muted = false
		if not sound.music_on:
			sound.toggle_music()
		hud.say("効果音と音楽あり", 1.5)
	elif sound.music_on:
		sound.toggle_music()
		hud.say("音楽なし", 1.5)
	else:
		sound.muted = true
		hud.say("音なし", 1.5)


func zoom_step(f: float) -> void:
	_zoom(f, cam.position)


func select_army() -> void:
	view.selection.clear()
	view.sel_building = null
	for u in sim.units:
		if u.team == my and not u.dead and not u.hidden and u.type != Defs.PEASANT:
			view.selection[u] = true
	if view.selection.is_empty():
		hud.say("まだ兵がいない", 1.5)


## 建設・攻撃移動・選択を順に取り消す
func cancel() -> void:
	box_mode = false
	if _build_type >= 0 or _attack_move:
		_build_type = -1
		_attack_move = false
	else:
		view.selection.clear()
		view.sel_building = null


func request_menu() -> void:
	if Time.get_ticks_msec() - _esc_at < 3000 or sim.winner >= 0:
		show_menu()
	else:
		_esc_at = Time.get_ticks_msec()
		hud.say("もう一度押すとメニューへ戻ります", 3.0)


func _zoom(f: float, at: Vector2) -> void:
	var old := cam.zoom.x
	var z := clampf(old * f, 0.3, 2.5)
	cam.position += (at - cam.position) * (1.0 - old / z)
	cam.zoom = Vector2(z, z)


func unit_at(p: Vector2, team := -1, not_team := -1) -> Sim.Unit:
	var best: Sim.Unit = null
	var reach := maxf(20.0, (32.0 if touch else 24.0) / cam.zoom.x)
	var best_d := reach * reach
	for u in sim.units:
		if u.dead or u.hidden or (team >= 0 and u.team != team) or u.team == not_team:
			continue
		var d := p.distance_squared_to(u.pos + Vector2(0, -10))
		if d < best_d:
			best_d = d
			best = u
	return best


func building_at(p: Vector2) -> Sim.Building:
	for b in sim.buildings:
		if not b.dead and b.dist(p) <= 0.0:
			return b
	return null


func _select(r: Rect2, add: bool) -> void:
	if not add:
		view.selection.clear()
	view.sel_building = null
	if r.size.length() < 8.0:
		var u := unit_at(r.position, my)
		if u != null:
			view.selection[u] = true
		else:
			var b := building_at(r.position)
			if b != null:
				view.selection.clear()
				view.sel_building = b
		return
	var hit := r.grow(6.0)
	var soldiers: Array = []
	var peasants: Array = []
	for u in sim.units:
		if u.team == my and not u.dead and not u.hidden and hit.has_point(u.pos + Vector2(0, -6)):
			(peasants if u.type == Defs.PEASANT else soldiers).append(u)
	# 兵がいれば農民は選ばない
	for u: Sim.Unit in (soldiers if not soldiers.is_empty() else peasants):
		view.selection[u] = true
	if view.selection.is_empty():
		var b := building_at(r.get_center())
		if b != null:
			view.sel_building = b


func _select_same(p: Vector2) -> void:
	var u := unit_at(p, my)
	if u == null:
		return
	view.selection.clear()
	view.sel_building = null
	var r := view.view_rect()
	for o in sim.units:
		if o.team == my and o.type == u.type and not o.dead and not o.hidden and r.has_point(o.pos):
			view.selection[o] = true


## 右クリックの命令。場所にある物で意味が変わる
func command_at(p: Vector2, facing := Vector2.ZERO) -> void:
	var b := view.sel_building
	if b != null:
		if b.team == my:
			issue(["rally", b.id, p])
			view.markers.append([p, 0.6, Color.WHITE])
		return
	var list: Array = view.selection.keys()
	if list.is_empty():
		return
	sound.play("order")
	var color := Color(0.4, 1.0, 0.5)
	var enemy := unit_at(p, -1, my)
	var target := building_at(p)
	var w := sim.world
	var t := w.tile_of(p)
	var tile := w.tiles[w.idx(t.x, t.y)]
	var peasants := list.filter(func(u: Sim.Unit) -> bool: return u.type == Defs.PEASANT)
	var others := list.filter(func(u: Sim.Unit) -> bool: return u.type != Defs.PEASANT)
	if enemy != null:
		issue(["attack_unit", _ids(list), enemy.id])
		color = Color(1, 0.3, 0.2)
	elif target != null and target.team != my:
		issue(["attack_building", _ids(others), target.id])
		color = Color(1, 0.3, 0.2)
	elif target != null and not peasants.is_empty():
		issue(["work", _ids(peasants), target.id])
		issue(["move", _ids(others), p, facing, false, -1])
	elif target == null and not peasants.is_empty() and (tile == World.TREE or tile == World.STONE or tile == World.ORE or tile == World.FIELD):
		issue(["gather", _ids(peasants), w.idx(t.x, t.y)])
		issue(["move", _ids(others), p, facing, false, -1])
		color = Color(1, 0.9, 0.3)
	else:
		issue(["move", _ids(list), p, facing, false, _shape_of(list)])
		if sim.can_form(list):
			sound.play("drum", -2.0)
	view.markers.append([p, 0.6, color])


var _shape := 0

func _shape_of(list: Array) -> int:
	for u: Sim.Unit in list:
		if u.formed:
			return _shape
	return -1


func form(shape: int) -> void:
	var list: Array = view.selection.keys()
	if not sim.can_form(list):
		hud.say("隊列には 将校・鼓手・歩兵15人以上 が必要")
		return
	_shape = shape
	var mid := Vector2.ZERO
	var face := Vector2.ZERO
	for u: Sim.Unit in list:
		mid += u.pos
		face.x += u.face
	mid /= list.size()
	face = Vector2(1, -1).normalized() if face.x >= 0 else Vector2(-1, 1).normalized()
	issue(["move", _ids(list), mid, face, false, shape])
	sound.play("drum")


func stop(hold: bool) -> void:
	issue(["stop", _ids(view.selection.keys()), hold])


func begin_attack_move() -> void:
	_attack_move = true
	hud.say("攻撃移動: 行き先を%s" % ("タップ" if touch else "左クリック"), 2.0)


func start_build(type: int) -> void:
	_build_type = type
	_attack_move = false
	if touch:
		hud.say("建てる場所を%s" % ("なぞる" if type == Defs.WALL else "タップ"), 3.0)
	if type == Defs.MINE:
		hud.say("鉱床(金・鉄・石炭の岩)の上に建てる", 3.0)


func _ghost_origin(p: Vector2) -> Vector2i:
	var d: Dictionary = Defs.BUILDINGS[_build_type]
	var x := int(floor(p.x / World.TS - d["w"] * 0.5 + 0.5))
	var y := int(floor(p.y / World.TS - d["h"] * 0.5 + 0.5))
	if _build_type == Defs.MINE:
		var t := sim.world.tile_of(p)
		var dep := sim.world.deposit_at(t.x, t.y)
		if dep >= 0:
			return Vector2i(dep % World.N, dep / World.N)
	return Vector2i(x, y)


func _update_ghost() -> void:
	if _build_type < 0:
		view.ghost = {}
		return
	var d: Dictionary = Defs.BUILDINGS[_build_type]
	var o := _ghost_origin(get_global_mouse_position())
	var ok := sim.world.can_place(o.x, o.y, d["w"], d["h"])
	if _build_type == Defs.MINE:
		var i := sim.world.idx(clampi(o.x, 0, World.N - 1), clampi(o.y, 0, World.N - 1))
		ok = sim.world.deposit_res.has(i) and sim.world.occupied[i] == 0
	view.ghost = {"rect": Rect2(Vector2(o) * World.TS, Vector2(d["w"], d["h"]) * World.TS), "ok": ok}


func _place(p: Vector2, keep: bool) -> void:
	var o := _ghost_origin(p)
	var d: Dictionary = Defs.BUILDINGS[_build_type]
	var fits := sim.world.can_place(o.x, o.y, d["w"], d["h"])
	if _build_type == Defs.MINE:
		var i := sim.world.idx(clampi(o.x, 0, World.N - 1), clampi(o.y, 0, World.N - 1))
		fits = sim.world.deposit_res.has(i) and sim.world.occupied[i] == 0
	if not fits or not _affordable(d["cost"]):
		hud.say("そこには建てられないか、資源が足りない", 2.0)
		return
	issue(["place", _build_type, o.x, o.y, _ids(view.selection.keys())])
	sound.play("order")
	if not keep:
		_build_type = -1


func _affordable(cost: Array) -> bool:
	for r in 6:
		if sim.stock[my][r] < cost[r]:
			return false
	return true


func place_wall(a: Vector2i, b: Vector2i) -> int:
	var count := issue(["wall", a, b, _ids(view.selection.keys())])
	if count == 0:
		hud.say("そこには建てられないか、石材が足りない", 2.0)
	else:
		sound.play("order")
	return count


func train(b: Sim.Building, type: int) -> void:
	if endless or Input.is_key_pressed(KEY_CTRL):
		issue(["endless", b.id, type])
		return
	if not _affordable(Defs.UNITS[type]["cost"]):
		hud.say("資源が足りない", 1.5)
		return
	issue(["train", b.id, type, 20 if many or Input.is_key_pressed(KEY_SHIFT) else 1])


func cancel_queue(b: Sim.Building) -> void:
	issue(["cancel", b.id])


func leave(b: Sim.Building) -> void:
	issue(["leave", b.id, 5])


func trade(b: Sim.Building, res: int, sell: bool) -> void:
	var lots := 5 if many or Input.is_key_pressed(KEY_SHIFT) else 1
	if issue(["trade", b.id, res, sell, lots]) == 0:
		hud.say("金が足りない" if not sell else "売る資源が足りない", 1.5)


func research(kind: int) -> void:
	if issue(["research", kind]) == 0:
		hud.say("資源が足りない", 1.5)


func _key(e: InputEventKey) -> void:
	var k := e.keycode
	if k >= KEY_4 and k <= KEY_9:
		if e.ctrl_pressed:
			groups[k] = view.selection.keys()
		elif groups.has(k):
			view.selection.clear()
			view.sel_building = null
			for u: Sim.Unit in groups[k]:
				if not u.dead and not u.hidden and u.team == my:
					view.selection[u] = true
			if not view.selection.is_empty() and Input.is_key_pressed(KEY_SPACE):
				cam.position = view.selection.keys()[0].pos
		return
	if not view.selection.is_empty():
		var builder := true
		for u: Sim.Unit in view.selection:
			if u.type != Defs.PEASANT:
				builder = false
				break
		if builder:
			for type in range(1, Defs.BUILDINGS.size()):
				if OS.get_keycode_string(k) == Defs.BUILDINGS[type]["key"]:
					start_build(type)
					return
		match k:
			KEY_A:
				begin_attack_move()
			KEY_S:
				stop(false)
			KEY_H:
				stop(true)
			KEY_1, KEY_2, KEY_3:
				form(k - KEY_1)
	match k:
		KEY_SPACE:
			toggle_pause()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD, KEY_SEMICOLON:
			change_speed(0.5)
		KEY_MINUS, KEY_KP_SUBTRACT:
			change_speed(-0.5)
		KEY_F1:
			hud.toggle_help()
		KEY_F2:
			sound.muted = not sound.muted
		KEY_F3:
			sound.toggle_music()
		KEY_F5:
			save_game()
		KEY_F9:
			load_game()
		KEY_PERIOD:
			_next_idle()
		KEY_COMMA:
			select_army()
		KEY_ESCAPE:
			if _build_type >= 0 or _attack_move or not view.selection.is_empty() or view.sel_building != null:
				cancel()
			else:
				request_menu()


func _next_idle() -> void:
	var idle := sim.units.filter(func(u: Sim.Unit) -> bool:
		return u.team == my and u.type == Defs.PEASANT and u.order == Sim.IDLE and not u.hidden and not u.dead)
	if idle.is_empty():
		hud.say("手の空いた農民はいない", 1.5)
		return
	_idle_next = (_idle_next + 1) % idle.size()
	view.selection.clear()
	view.sel_building = null
	view.selection[idle[_idle_next]] = true
	cam.position = idle[_idle_next].pos
