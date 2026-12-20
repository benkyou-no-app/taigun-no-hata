extends CanvasLayer
## 画面の上の表示(資源・命令ボタン・ミニマップ)。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")

var game  # main.gd
var theme_res: Theme

var _top: Label
var _info: Label
var _buttons: GridContainer
var _tip: Label
var _panel: PanelContainer
var _msg: Label
var _msg_t := 0.0
var _mini: TextureRect
var _mini_img: Image
var _mini_tex: ImageTexture
var _mini_base: Image
var _mini_t := 0.0
var _key := ""
var _help: PanelContainer
var _goals: PanelContainer
var _goals_text: Label
var _result: PanelContainer
var _rain: Control
var _box_button: Button
var _was_raining := false
var _goal_t := 0.0


static func make_theme() -> Theme:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Yu Gothic UI", "Meiryo", "MS Gothic", "Noto Sans CJK JP"])
	var th := Theme.new()
	th.default_font = font
	th.default_font_size = 15
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.13, 0.09, 0.06, 0.93)
	panel.border_color = Color(0.68, 0.54, 0.3)
	panel.set_border_width_all(2)
	panel.set_content_margin_all(8)
	panel.set_corner_radius_all(6)
	panel.shadow_color = Color(0, 0, 0, 0.45)
	panel.shadow_size = 8
	th.set_stylebox("panel", "PanelContainer", panel)
	for state: Array in [["normal", 0.24], ["hover", 0.36], ["pressed", 0.16], ["disabled", 0.14]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(state[1], state[1] * 0.75, state[1] * 0.45)
		sb.border_color = Color(0.68, 0.54, 0.3)
		sb.set_border_width_all(1)
		sb.set_content_margin_all(6)
		sb.set_corner_radius_all(5)
		sb.border_width_bottom = 3 if state[0] != "pressed" else 1
		th.set_stylebox(state[0], "Button", sb)
	return th


func setup(g) -> void:
	game = g
	theme_res = make_theme()
	layer = 2
	var root := Control.new()
	root.theme = theme_res
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_rain = Control.new()
	_rain.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rain.visible = false
	_rain.draw.connect(_draw_rain)
	root.add_child(_rain)

	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	root.add_child(top)
	_top = Label.new()
	top.add_child(_top)

	# 下は帯を作らず、地図と(選んでいる時だけの)命令の箱を小さく置く
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(row)

	var map_box := PanelContainer.new()
	map_box.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(map_box)
	_mini = TextureRect.new()
	_mini.custom_minimum_size = Vector2.ONE * (120.0 if game.touch else 150.0)
	_mini.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mini.gui_input.connect(_mini_input)
	map_box.add_child(_mini)

	_panel = PanelContainer.new()
	_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	_panel.visible = false
	row.add_child(_panel)
	var inner := HBoxContainer.new()
	inner.add_theme_constant_override("separation", 10)
	_panel.add_child(inner)
	_info = Label.new()
	_info.custom_minimum_size = Vector2(190, 0)
	_info.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_info.add_theme_font_size_override("font_size", 13)
	inner.add_child(_info)
	var col := VBoxContainer.new()
	inner.add_child(col)
	_buttons = GridContainer.new()
	_buttons.columns = 5 if game.touch else 6
	col.add_child(_buttons)
	_tip = Label.new()
	_tip.add_theme_color_override("font_color", Color(0.95, 0.85, 0.55))
	_tip.add_theme_font_size_override("font_size", 13)
	_tip.visible = false
	col.add_child(_tip)

	# マウスや指だけで操作できるように、左端にボタンを並べる
	var tools := GridContainer.new()
	tools.columns = 2
	tools.position = Vector2(8, 52)
	root.add_child(tools)
	var list := [["メニュー", game.request_menu], ["停止/再開", game.toggle_pause], ["速く", game.change_speed.bind(0.5)],
		["遅く", game.change_speed.bind(-0.5)], ["拡大", game.zoom_step.bind(1.25)], ["縮小", game.zoom_step.bind(0.8)],
		["全軍", game.select_army], ["手すき農民", game._next_idle], ["解除", game.cancel], ["説明", toggle_help], ["保存", game.save_game], ["音", game.cycle_sound]]
	for item: Array in list:
		var b := _tool(tools, item[0])
		b.pressed.connect(item[1])
	for item: Array in [["まとめて", func(on: bool) -> void: game.many = on], ["無限訓練", func(on: bool) -> void: game.endless = on]]:
		var t := _tool(tools, item[0])
		t.toggle_mode = true
		t.toggled.connect(item[1])
	if game.touch:
		_box_button = _tool(tools, "範囲選択")
		_box_button.toggle_mode = true
		_box_button.toggled.connect(func(on: bool) -> void: game.box_mode = on)

	_msg = Label.new()
	_msg.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_msg.offset_top = 48
	_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg.add_theme_font_size_override("font_size", 24)
	_msg.add_theme_color_override("font_outline_color", Color.BLACK)
	_msg.add_theme_constant_override("outline_size", 6)
	_msg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_msg)

	_help = PanelContainer.new()
	_help.set_anchors_preset(Control.PRESET_CENTER)
	_help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_help.grow_vertical = Control.GROW_DIRECTION_BOTH
	_help.visible = false
	root.add_child(_help)
	var h := Label.new()
	h.text = """【スマホ】
タップ … 選択 / 命令 (兵をもう一度タップで同じ兵種)    なぞる … 画面移動
2本指 … 拡大縮小    左の「範囲選択」を押してなぞる … まとめて選択

【PC】
左クリック / ドラッグ … 選択   (ダブルクリック: 画面内の同じ兵種)
右クリック … 移動・攻撃・採集・建築   右ドラッグ … 向きを決めて移動
A → クリック … 攻撃移動    S … 停止    H … その場を守る
1〜3キー … 隊列を選ぶ (将校+鼓手+歩兵15人以上)
Ctrl+4〜9 … 部隊登録   4〜9 … 呼び出し
矢印 / WASD / 画面端 … 画面移動   ホイール … 拡大縮小
Space … 一時停止   + / - … ゲーム速度   F1 … この説明   Esc … 解除 (2回でメニュー)
F2 … 効果音   F3 … 音楽   F5 … 保存   F9 … 読み込み
城壁 [R] は左ドラッグで一列に引ける(門はないので出入り口は空けておく)
. … 手の空いた農民へ   , … 軍全体を選択

【勝つには】
農民を選んで 森・石・金鉱石 を右クリックすると 木材・石材・金 を集める。
食料は風車小屋の畑、鉄と石炭は鉱床に鉱山を建てて掘る(金の鉱床もある)。
竜騎兵は馬に乗った銃兵で、厩舎で育てる。
兵舎で兵を大量に育てて、敵の町の中心と軍事施設をすべて壊せば勝ち。
擲弾兵は城壁と建物に強い。市場 [U] では資源と金を交換できる。
4分ごとに1分間の雨が降り、銃が当たりにくく大砲と擲弾の装填が遅くなる。
食料が尽きると兵は飢え、金・鉄・石炭が尽きると銃と大砲が撃てない。
護衛のいない農民と大砲は、敵に近づかれると奪われる。"""
	_help.add_child(h)

	_goals = PanelContainer.new()
	_goals.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_goals.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_goals.offset_top = 44
	_goals.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_goals.visible = false
	root.add_child(_goals)
	_goals_text = Label.new()
	_goals.add_child(_goals_text)

	_result = PanelContainer.new()
	_result.set_anchors_preset(Control.PRESET_CENTER)
	_result.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_result.grow_vertical = Control.GROW_DIRECTION_BOTH
	_result.visible = false
	root.add_child(_result)

	_build_minimap_base()


func _order_word() -> String:
	return "タップ" if game.touch else "右クリック"


func _tool(box: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(92, 40 if game.touch else 34)
	b.add_theme_font_size_override("font_size", 14)
	b.focus_mode = Control.FOCUS_NONE
	box.add_child(b)
	return b


func show_result(won: bool) -> void:
	var sim: Sim = game.sim
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(380, 0)
	_result.add_child(box)
	var title := Label.new()
	title.text = "勝利" if won else "敗北"
	title.add_theme_font_size_override("font_size", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var body := Label.new()
	var t := "戦った時間  %02d:%02d\n倒した敵  %d\n失った味方  %d\n味方の兵の最大数  %d" % [int(sim.time) / 60, int(sim.time) % 60, sim.kills[game.my], sim.lost[game.my], sim.peak[game.my]]
	if game.waves != null:
		t += "\nしのいだ波  %d / %d" % [game.waves.wave if won else maxi(0, game.waves.wave - 1), game.waves.TOTAL]
	body.text = t
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(body)
	for item: Array in [["戦場を眺める", func() -> void: _result.visible = false], ["メニューへ", game.show_menu]]:
		var b := Button.new()
		b.text = item[0]
		b.pressed.connect(item[1])
		box.add_child(b)
	_result.visible = true
	_goals.visible = false


func _update_goals() -> void:
	var sim: Sim = game.sim
	if not sim.economy or sim.winner >= 0:
		_goals.visible = false
		return
	_goals.visible = true
	if game.waves != null:
		var left := int(maxf(0.0, game.waves.next_time - sim.time))
		var next := "次の波まで %d秒" % left if game.waves.wave < game.waves.TOTAL else "最後の波を撃退せよ"
		_goals_text.text = "【防衛戦】 町の中心を守れ\n波 %d / %d\n%s" % [game.waves.wave, game.waves.TOTAL, next]
		return
	var have := {}
	for b in sim.buildings:
		if b.team == game.my and b.done:
			have[b.type] = true
	var soldiers := 0
	var officer := false
	var drummer := false
	for u in sim.units:
		if u.team == game.my and u.type != Defs.PEASANT:
			soldiers += 1
			officer = officer or u.type == Defs.OFFICER
			drummer = drummer or u.type == Defs.DRUMMER
	var list := [["風車小屋を建てて食料を集める", have.has(Defs.MILL)], ["鉱山を建てる", have.has(Defs.MINE)],
		["兵舎を建てる", have.has(Defs.BARRACKS)], ["兵を50人そろえる", soldiers >= 50],
		["将校と鼓手を育てる", officer and drummer], ["敵国を滅ぼす", false]]
	var t := "【目標】"
	for g: Array in list:
		t += "\n%s %s" % ["■" if g[1] else "□", g[0]]
	_goals_text.text = t


func toggle_help() -> void:
	_help.visible = not _help.visible


func say(text: String, sec := 3.0) -> void:
	_msg.text = text
	_msg_t = sec


func _build_minimap_base() -> void:
	var w: World = game.sim.world
	_mini_base = Image.create_empty(World.N, World.N, false, Image.FORMAT_RGBA8)
	var colors := [Color(0.34, 0.5, 0.22), Color(0.16, 0.36, 0.6), Color(0.45, 0.6, 0.62), Color(0.5, 0.45, 0.38),
		Color(0.15, 0.3, 0.12), Color(0.65, 0.65, 0.68), Color(0.8, 0.68, 0.3), Color(1.0, 0.82, 0.2), Color(1.0, 0.7, 0.1)]
	for y in World.N:
		for x in World.N:
			_mini_base.set_pixel(x, y, colors[w.tiles[w.idx(x, y)]])
	_mini_img = _mini_base.duplicate()
	_mini_tex = ImageTexture.create_from_image(_mini_img)
	_mini.texture = _mini_tex


func _update_minimap() -> void:
	var sim: Sim = game.sim
	_mini_img.copy_from(_mini_base)
	for b in sim.buildings:
		_mini_img.fill_rect(Rect2i(b.x, b.y, b.w, b.h), Defs.TEAM_COLORS[b.team].lightened(0.15))
	for u in sim.units:
		if not u.dead and not u.hidden:
			var t := sim.world.tile_of(u.pos)
			_mini_img.fill_rect(Rect2i(t.x, t.y, 2, 2), Defs.TEAM_COLORS[u.team].lightened(0.35))
	var r: Rect2 = game.view.view_rect()
	var x0 := clampi(int(r.position.x / World.TS), 0, World.N - 1)
	var y0 := clampi(int(r.position.y / World.TS), 0, World.N - 1)
	var x1 := clampi(int(r.end.x / World.TS), 0, World.N - 1)
	var y1 := clampi(int(r.end.y / World.TS), 0, World.N - 1)
	_mini_img.fill_rect(Rect2i(x0, y0, x1 - x0 + 1, 1), Color.WHITE)
	_mini_img.fill_rect(Rect2i(x0, y1, x1 - x0 + 1, 1), Color.WHITE)
	_mini_img.fill_rect(Rect2i(x0, y0, 1, y1 - y0 + 1), Color.WHITE)
	_mini_img.fill_rect(Rect2i(x1, y0, 1, y1 - y0 + 1), Color.WHITE)
	_mini_tex.update(_mini_img)


func _mini_input(e: InputEvent) -> void:
	var pressed: bool = e is InputEventMouseButton and e.pressed
	var dragging: bool = e is InputEventMouseMotion and (e.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
	if not pressed and not dragging:
		return
	var p: Vector2 = e.position / _mini.size * World.SIZE
	if pressed and e.button_index == MOUSE_BUTTON_RIGHT:
		game.command_at(p)
	elif dragging or e.button_index == MOUSE_BUTTON_LEFT:
		game.cam.position = p


func _button(text: String, tip: String, action: Callable, enabled := true, art_name := "") -> void:
	var b := Button.new()
	b.text = text
	if art_name != "":
		b.icon = game.art.icon(art_name)
		b.expand_icon = true
		b.add_theme_constant_override("icon_max_width", 24)
	b.custom_minimum_size = Vector2(114, 46) if game.touch else Vector2(138, 44)
	b.add_theme_font_size_override("font_size", 14)
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = not enabled
	b.pressed.connect(func() -> void:
		game.sound.play("click")
		action.call()
		_key = "")
	b.mouse_entered.connect(func() -> void:
		_tip.text = tip
		_tip.visible = true)
	b.mouse_exited.connect(func() -> void: _tip.visible = false)
	_buttons.add_child(b)


func _rebuild_buttons() -> void:
	for c in _buttons.get_children():
		_buttons.remove_child(c)
		c.queue_free()
	_tip.visible = false
	var sim: Sim = game.sim
	var b: Sim.Building = game.view.sel_building
	if b != null:
		if b.team != game.my or not b.done:
			return
		for type: int in Defs.BUILDINGS[b.type]["trains"]:
			var d: Dictionary = Defs.UNITS[type]
			var tip := "%s: %s   (Shift=20人 / Ctrl=無限に訓練)" % [d["name"], Defs.cost_text(d["cost"])]
			var mark := " ∞" if b.endless == type else ""
			_button(d["name"] + mark, tip, game.train.bind(b, type), true, "u%d_%d_0" % [game.my, type])
		if not Defs.BUILDINGS[b.type]["trains"].is_empty():
			_button("訓練を取消", "待ち行列を取り消して代金を戻す", game.cancel_queue.bind(b))
		if b.type == Defs.SMITHY:
			for kind in 3:
				var lv: int = sim.upgrades[game.my][kind]
				var cost: Array = []
				for c: int in Defs.UPGRADES[kind]["cost"]:
					cost.append(c * (lv + 1))
				var name: String = Defs.UPGRADES[kind]["name"]
				_button("%s\nLv%d" % [name.get_slice(" ", 0), lv], "%s: %s" % [name, Defs.cost_text(cost)],
					game.research.bind(kind), lv < Defs.UPGRADE_MAX)
		if b.type == Defs.MARKET:
			for sell in [true, false]:
				for res: int in Defs.TRADABLE:
					var tip := "%s100を金%dで売る" % [Defs.RES_NAMES[res], Defs.SELL_GOLD] if sell else "金%dで%s100を買う" % [Defs.BUY_GOLD, Defs.RES_NAMES[res]]
					_button("%s %s" % [Defs.RES_NAMES[res], "を売る" if sell else "を買う"], tip + "   (Shift=5回)", game.trade.bind(b, res, sell))
				if sell and _buttons.columns == 6:
					_buttons.add_child(Control.new())  # 買うボタンを次の段にそろえる
		if b.type == Defs.MINE:
			_button("5人出す", "鉱山から農民を出す", game.leave.bind(b))
		return
	if game.view.selection.is_empty():
		return
	var peasants := false
	var soldiers := false
	for u: Sim.Unit in game.view.selection:
		if u.type == Defs.PEASANT:
			peasants = true
		else:
			soldiers = true
	if peasants and not soldiers:
		for type in range(1, Defs.BUILDINGS.size()):
			var d: Dictionary = Defs.BUILDINGS[type]
			_button("%s [%s]" % [d["name"], d["key"]], "%s: %s" % [d["name"], Defs.cost_text(d["cost"])], game.start_build.bind(type), true, "b%d_%d" % [game.my, type])
		var t: Dictionary = Defs.BUILDINGS[0]
		_button(t["name"], "%s: %s" % [t["name"], Defs.cost_text(t["cost"])], game.start_build.bind(0), true, "b%d_0" % game.my)
	else:
		_button("攻撃移動 [A]", "敵と戦いながら進む", game.begin_attack_move)
		_button("停止 [S]", "今の命令をやめる", game.stop.bind(false))
		_button("守備 [H]", "その場を動かず、届く敵だけ攻撃する", game.stop.bind(true))
		var can: bool = sim.can_form(game.view.selection.keys())
		var why := "" if can else "(将校1人+鼓手1人+歩兵15人以上を一緒に選ぶと使える)"
		for i in 3:
			var names := ["横陣", "縦陣", "方陣"]
			_button("%s [%d]" % [names[i], i + 1], "%sを組む。隊列中は防御と命中が上がる%s" % [names[i], why], game.form.bind(i), can)


func _draw_rain() -> void:
	var size := _rain.size
	var t := Time.get_ticks_msec() / 1000.0
	var lines := PackedVector2Array()
	for i in 260:
		var x := fposmod(i * 173.7 - t * 160.0, size.x + 40.0)
		var y := fposmod(i * 97.3 + t * (620.0 + i % 7 * 40.0), size.y + 40.0) - 20.0
		lines.append(Vector2(x, y))
		lines.append(Vector2(x - 5.0, y + 18.0))
	_rain.draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.15, 0.3, 0.16))
	_rain.draw_multiline(lines, Color(0.75, 0.83, 1.0, 0.4), 1.0)


func update(delta: float) -> void:
	var sim: Sim = game.sim
	var raining := sim.raining()
	if raining != _was_raining:
		_was_raining = raining
		say("雨が降ってきた。銃が当たりにくくなる" if raining else "雨が上がった", 4.0)
	if _box_button != null:
		_box_button.set_pressed_no_signal(game.box_mode)
	_rain.visible = raining
	if raining:
		_rain.queue_redraw()
	_msg_t -= delta
	_msg.visible = _msg_t > 0.0
	var clock := "%02d:%02d" % [int(sim.time) / 60, int(sim.time) % 60]
	if raining:
		clock += " 雨"
	if sim.economy:
		var s: Array = sim.stock[game.my]
		var parts: PackedStringArray = []
		for r in 6:
			parts.append("%s %d" % [Defs.RES_NAMES[r], s[r]])
		var warn := ""
		if sim.starving[game.my]:
			warn += "  ⚠飢え"
		if sim.unpaid[game.my]:
			warn += "  ⚠給金切れ"
		if sim.no_powder[game.my]:
			warn += "  ⚠弾薬切れ"
		var peace := ""
		if sim.time < sim.peace:
			peace = "  平和あと%d秒" % int(sim.peace - sim.time)
		_top.text = "%s    人口 %d/%d    %s  x%.1f%s%s%s" % ["   ".join(parts), sim.pop[game.my], sim.pop_cap[game.my], clock, game.speed, "  【停止中】" if game.paused else "", peace, warn]
	else:
		var enemies := 0
		for t in sim.teams:
			if t != game.my:
				enemies += sim.pop[t]
		_top.text = "大会戦   味方 %d 人    敵 %d 人    倒した %d / 失った %d    %s  x%.1f%s" % [sim.pop[game.my], enemies, sim.kills[game.my], sim.lost[game.my], clock, game.speed, "  【停止中】" if game.paused else ""]

	var b: Sim.Building = game.view.sel_building
	var sel: Dictionary = game.view.selection
	var key := ""
	if b != null:
		var d: Dictionary = Defs.BUILDINGS[b.type]
		var t := "%s (%s)\n耐久 %d / %d" % [d["name"], Defs.TEAM_NAMES[b.team], int(b.hp), int(d["hp"])]
		if not b.done:
			t += "\n建設中 %d%%\n農民を選んで%sで建築" % [int(b.progress / d["work"] * 100.0), _order_word()]
		if b.type == Defs.MINE:
			t += "\n%sの鉱山  作業員 %d/15\n農民を%sで送る" % [Defs.RES_NAMES[b.res], b.miners.size(), _order_word()]
		if not b.queue.is_empty():
			t += "\n訓練中: %s (残り%d人)" % [Defs.UNITS[b.queue[0]]["name"], b.queue.size()]
			if sim.pop[b.team] >= sim.pop_cap[b.team]:
				t += "\n人口の上限。民家を建てよう"
		if b.done and not d["trains"].is_empty():
			t += "\n%sで集合地点" % _order_word()
		_info.text = t
		key = "b%d_%s_%d_%s" % [b.id, b.done, b.endless, str(sim.upgrades[game.my])]
	elif not sel.is_empty():
		var counts: Array = []
		counts.resize(Defs.UNIT_COUNT)
		counts.fill(0)
		var one: Sim.Unit = null
		for u: Sim.Unit in sel:
			counts[u.type] += 1
			one = u
		var t := "%d 人を選択" % sel.size()
		if sel.size() == 1:
			t = "%s\n体力 %d / %d" % [Defs.UNITS[one.type]["name"], int(one.hp), int(Defs.UNITS[one.type]["hp"])]
		else:
			for i in Defs.UNIT_COUNT:
				if counts[i] > 0:
					t += "\n%s %d" % [Defs.UNITS[i]["name"], counts[i]]
		_info.text = t
		key = "u%s_%s" % [str(counts.map(func(n: int) -> bool: return n > 0)), sim.can_form(sel.keys())]
	else:
		key = "none"
	_panel.visible = key != "none"
	if key != _key:
		_key = key
		_rebuild_buttons()

	_goal_t -= delta
	if _goal_t <= 0.0:
		_goal_t = 0.5
		_update_goals()

	_mini_t -= delta
	if _mini_t <= 0.0:
		_mini_t = 0.25
		_update_minimap()
