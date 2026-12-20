extends Node
## 自動テスト (-- --test) と画面撮影 (-- --shot 保存先フォルダ)

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")
const Ai := preload("res://ai.gd")

var game
var _fails := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--nettest"):
		_online_test()
	elif args.has("--shot"):
		_shots(args[args.find("--shot") + 1])
	else:
		var script: GDScript = load("res://sim.gd")
		if not script.can_instantiate():
			print("RESULT: NG (スクリプトを読めません)")
			get_tree().quit(1)
			return
		_tests()
		print("RESULT: %s (失敗 %d)" % ["OK" if _fails == 0 else "NG", _fails])
		get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1


func _run(sim: Sim, seconds: float, ai: Ai = null, ai2: Ai = null) -> void:
	for i in int(seconds / Sim.DT):
		sim.step()
		if ai != null:
			ai.update(Sim.DT)
		if ai2 != null:
			ai2.update(Sim.DT)
		sim.events.clear()


func _tests() -> void:
	# 経済
	for s in [1, 2, 3, 4, 5]:
		var sim := Sim.new()
		sim.setup_campaign(s, 1500)
		var a := sim.world.starts[0]
		var b := sim.world.starts[1]
		var dist := sim.world.field_to(sim.world.idx(b.x, b.y + 4))
		_check(dist[sim.world.idx(a.x, a.y + 4)] < (1 << 28), "マップ%d: 拠点どうしがつながっている" % s)

	var sim := Sim.new()
	sim.setup_campaign(1, 1500)
	var peasants: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == 0)
	var town: Sim.Building = sim.buildings[0]
	var tree := sim.world.find_resource(town.center(), World.TREE, 40)
	var wood: int = sim.stock[0][Defs.WOOD]
	sim.order_gather(peasants.slice(0, 6), tree)
	_run(sim, 45.0)
	_check(sim.stock[0][Defs.WOOD] > wood, "木を集めて運ぶ (%d -> %d)" % [wood, sim.stock[0][Defs.WOOD]])

	# 町のそばの石と金
	for item: Array in [[World.STONE, Defs.STONE, "石"], [World.ORE, Defs.GOLD, "金"]]:
		var tile := sim.world.find_resource(town.center(), item[0], 12)
		var had: int = sim.stock[0][item[1]]
		sim.order_gather(peasants.slice(12, 18), tile)
		_run(sim, 40.0)
		_check(tile >= 0 and sim.stock[0][item[1]] > had, "町のそばの%sを集める (%d -> %d)" % [item[2], had, sim.stock[0][item[1]]])
	sim.order_stop(peasants.slice(12, 18), false)

	var mill: Sim.Building = null
	for r in range(5, 14):
		if mill == null:
			mill = sim.place(0, Defs.MILL, town.x + r, town.y - 2)
	_check(mill != null, "風車を置ける")
	sim.order_work(peasants.slice(6, 12), mill)
	var food: int = sim.stock[0][Defs.FOOD]
	_run(sim, 60.0)
	_check(mill.done, "風車が建つ")
	_check(sim.stock[0][Defs.FOOD] > food, "畑から食料を集める (%d -> %d)" % [food, sim.stock[0][Defs.FOOD]])

	var mine: Sim.Building = null
	for i: int in sim.world.deposit_res:
		var x := i % World.N
		var y := i / World.N
		if mine == null and Vector2(x - town.x, y - town.y).length() < 20:
			mine = sim.place(0, Defs.MINE, x, y)
	_check(mine != null, "鉱床に鉱山を置ける")
	var res_before: int = sim.stock[0][mine.res]
	sim.order_work(peasants.slice(12, 18), mine)
	_run(sim, 60.0)
	_check(mine.done and mine.miners.size() > 0, "鉱山に農民が入る (%d人)" % mine.miners.size())
	_check(sim.stock[0][mine.res] > res_before, "鉱山が資源を生む")

	var barracks := sim.add_building(0, Defs.BARRACKS, town.x - 7, town.y - 5, true)
	sim.stock[0] = [9000, 9000, 9000, 9000, 9000, 9000]
	_run(sim, 1.1)
	var before := sim.pop[0] as int
	_check(sim.enqueue(barracks, Defs.MUSKET, 20) == 20, "兵をまとめて予約できる")
	sim.enqueue(barracks, Defs.OFFICER, 1)
	sim.enqueue(barracks, Defs.DRUMMER, 1)
	_run(sim, 80.0)
	_check(sim.pop[0] >= before + 22, "兵が訓練される (%d -> %d)" % [before, sim.pop[0]])

	var army: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == 0 and u.type != Defs.PEASANT)
	_check(sim.can_form(army), "将校と鼓手がいれば隊列を組める")
	var dest := sim.world.nearest_open(town.center() + Vector2(200, -320))
	sim.order_move(army, dest, Vector2(1, 0), false, 0)
	_run(sim, 40.0)
	var far := 0
	for u: Sim.Unit in army:
		if u.pos.distance_to(dest) > 260.0:
			far += 1
	_check(far == 0, "隊列が目的地に着く (遅れ %d人)" % far)

	# 川を越える長距離移動
	var goal := sim.world.center(sim.world.starts[1].x - 8, sim.world.starts[1].y + 8)
	goal = sim.world.nearest_open(goal)
	var walker := sim.add_unit(0, Defs.CAVALRY, dest)
	sim.order_move([walker], goal)
	_run(sim, 100.0)
	_check(walker.pos.distance_to(goal) < 60.0, "川の浅瀬を通って敵地まで行ける (残り %d)" % int(walker.pos.distance_to(goal)))

	# 戦闘の相性
	var pike := _duel(Defs.PIKE, 40, Defs.CAVALRY, 20)
	_check(pike[0] > pike[1], "槍兵は騎兵に強い %s" % str(pike))
	var shot := _duel(Defs.MUSKET, 40, Defs.PIKE, 40)
	_check(shot[1] < 40, "銃兵は射撃で敵を倒す %s" % str(shot))

	# 大砲の鹵獲
	var cap := Sim.new()
	cap.setup_battle(1, 0)
	cap.units.clear()
	var mid := cap.world.nearest_open(Vector2.ONE * World.SIZE * 0.5)
	var cannon := cap.add_unit(1, Defs.CANNON, mid)
	var guard := cap.add_unit(0, Defs.PIKE, mid + Vector2(30, 0))
	cap.order_stop([guard], true)
	cap.stock[1][Defs.GOLD] = 0
	cap.unpaid[1] = true
	_run(cap, 1.2)
	_check(cannon.team == 0, "護衛のいない大砲は奪える")

	# 竜騎兵
	var dragoon := _duel(Defs.DRAGOON, 30, Defs.PIKE, 20)
	_check(dragoon[1] < 20, "竜騎兵は撃って戦える %s" % str(dragoon))

	# 擲弾兵・市場・雨
	var boom := _duel(Defs.GRENADIER, 30, Defs.PIKE, 30)
	_check(boom[1] < 30, "擲弾兵は投げて戦える %s" % str(boom))
	var shop := Sim.new()
	shop.setup_campaign(1, 1500)
	var market := shop.add_building(0, Defs.MARKET, shop.buildings[0].x + 6, shop.buildings[0].y, true)
	var had: Array = shop.stock[0].duplicate()
	_check(shop.apply(0, ["trade", market.id, Defs.WOOD, true, 1]) == 1 and shop.stock[0][Defs.WOOD] == had[Defs.WOOD] - 100 and shop.stock[0][Defs.GOLD] == had[Defs.GOLD] + 40, "市場で木材を売れる")
	_check(shop.apply(0, ["trade", market.id, Defs.IRON, false, 1]) == 1 and shop.stock[0][Defs.IRON] == had[Defs.IRON] + 100, "市場で鉄を買える")
	_check(shop.apply(1, ["trade", market.id, Defs.WOOD, true, 1]) == 0, "敵の市場は使えない")
	_check(not shop.raining(), "始まりは晴れ")
	shop.time = 200.0
	_check(shop.raining(), "4分目は雨")

	# 城壁
	var fort := Sim.new()
	fort.setup_campaign(1, 1500)
	game.sim = fort
	game.view = load("res://view.gd").new()
	game.sound.muted = true
	var tc: Sim.Building = fort.buildings[0]
	var from := Vector2i(tc.x - 3, tc.y - 3)
	var n: int = game.place_wall(from, from + Vector2i(8, 3))
	_check(n >= 10, "城壁を一列に引ける (%d個)" % n)
	var walls: Array = fort.buildings.filter(func(b: Sim.Building) -> bool: return b.type == Defs.WALL)
	var masons: Array = fort.units.filter(func(u: Sim.Unit) -> bool: return u.team == 0).slice(0, 8)
	fort.order_work(masons, walls[0])
	_run(fort, 60.0)
	_check(walls.all(func(b: Sim.Building) -> bool: return b.done), "農民が城壁を順に建てる")
	game.view.free()
	game.view = null

	# 保存と読み込み
	var data: Dictionary = bytes_to_var(var_to_bytes(fort.to_data()))
	var copy := Sim.new()
	copy.from_data(data)
	_check(copy.units.size() == fort.units.size() and copy.buildings.size() == fort.buildings.size() and copy.stock == fort.stock,
		"保存して読み込むと同じ状態になる")
	_run(copy, 10.0)
	_check(copy.pop == fort.pop, "読み込んだ後も進行できる")
	game.sim = null

	# 防衛戦
	var def := Sim.new()
	def.setup_campaign(2, 2500)
	var w: RefCounted = load("res://waves.gd").new()
	w.setup(def, 1)
	for i in int(400.0 / Sim.DT):
		def.step()
		w.update(Sim.DT)
		def.events.clear()
		if def.winner >= 0:
			break
	_check(w.wave >= 2, "防衛戦で敵の波が来る (第%d波)" % w.wave)
	_check(def.winner == 1, "守らないと町が落ちて敗北になる")

	_net_tests()

	# コンピューター同士で長く遊ばせる
	var war := Sim.new()
	war.setup_campaign(7, 1500)
	war.peace = 300.0
	var a0 := Ai.new()
	a0.setup(war, 0, 2)
	var a1 := Ai.new()
	a1.setup(war, 1, 1)
	var t0 := Time.get_ticks_msec()
	for minute in 25:
		var m0 := Time.get_ticks_msec()
		var f0 := war.world.fields_built
		_run(war, 60.0, a0, a1)
		print("    (%d分目: 計算%.1f秒 経路地図%d回 建物%d)" % [minute + 1, (Time.get_ticks_msec() - m0) / 1000.0, war.world.fields_built - f0, war.buildings.size()])
		if Time.get_ticks_msec() - t0 > 150000:
			break
		if minute % 5 == 4 or war.winner >= 0:
			print("  %2d分 人口 %s/%s 撃破 %s 建物 %d  資源A %s B %s" % [minute + 1, str(war.pop), str(war.pop_cap), str(war.kills), war.buildings.size(), str(war.stock[0]), str(war.stock[1])])
		if war.winner >= 0:
			break
	print("  対戦シミュレーション %.1f秒" % ((Time.get_ticks_msec() - t0) / 1000.0))
	_check(war.kills[0] + war.kills[1] > 50, "コンピューターが軍を作って戦う")

	# 大軍の処理速度
	for per_side in [600, 1500]:
		var big := Sim.new()
		big.setup_battle(3, per_side)
		for t in 2:
			var list: Array = big.units.filter(func(u: Sim.Unit) -> bool: return u.team == t)
			big.order_move(list, Vector2.ONE * World.SIZE * 0.5, Vector2.ZERO, true, 0)
		var worst := 0
		var total := 0
		var steps := 1200
		for i in steps:
			var start := Time.get_ticks_usec()
			big.step()
			var el := Time.get_ticks_usec() - start
			total += el
			worst = maxi(worst, el)
			big.events.clear()
		print("  %d人: 1ステップ平均 %.1fms / 最大 %.1fms (50ms以内なら等速)  撃破 %s" % [per_side * 2, total / 1000.0 / steps, worst / 1000.0, str(big.kills)])
		_check(total / steps < 45000, "%d人の会戦が等速で進む" % (per_side * 2))


func _duel(a: int, na: int, b: int, nb: int) -> Array:
	var sim := Sim.new()
	sim.setup_battle(2, 0)
	sim.units.clear()
	sim.pop = [0, 0]
	var mid := Vector2.ONE * World.SIZE * 0.5
	var side := Vector2(1, 1).normalized()
	var fwd := Vector2(1, -1).normalized()
	for i in na:
		sim.add_unit(0, a, sim.world.nearest_open(mid - fwd * 90.0 + side * (i % 10 - 5) * 20.0 - fwd * (i / 10) * 20.0))
	for i in nb:
		sim.add_unit(1, b, sim.world.nearest_open(mid + fwd * 90.0 + side * (i % 10 - 5) * 20.0 + fwd * (i / 10) * 20.0))
	for i in 600:
		for t in 2:
			if i % 100 == 0:
				var idle: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == t and u.order == Sim.IDLE and u.target == null)
				sim.order_move(idle, mid, Vector2.ZERO, true)
		sim.step()
		sim.events.clear()
	var left := [0, 0]
	for u in sim.units:
		if not u.dead:
			left[u.team] += 1
	return left


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _save(dir: String, name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dir.path_join(name))
	print("saved ", name, " fps=", Engine.get_frames_per_second())


func _shots(dir: String) -> void:
	await _frames(2)
	game.show_menu()
	await _frames(180)
	await _save(dir, "menu.png")

	game.start_campaign(1)
	game.ais.clear()
	var sim: Sim = game.sim
	var town: Sim.Building = sim.buildings[0]
	var mine: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == 0)
	sim.order_gather(mine.slice(0, 6), sim.world.find_resource(town.center(), World.TREE, 40))
	var mill := sim.add_building(0, Defs.MILL, town.x + 7, town.y + 3, true)
	sim.order_work(mine.slice(6, 12), mill)
	sim.add_building(0, Defs.BARRACKS, town.x - 7, town.y - 5, true)
	sim.add_building(0, Defs.HOUSE, town.x + 1, town.y - 5, true)
	sim.add_building(0, Defs.STABLE, town.x + 6, town.y + 5, true)
	for i in 120:
		sim.add_unit(0, Defs.MUSKET if i < 60 else Defs.PIKE, town.center() + Vector2((i % 20) * 19 - 180, -330 - (i / 20) * 19))
	for i in 200:
		sim.step()
	game.view.sel_building = town
	await _frames(60)
	await _save(dir, "town.png")

	# 市場・擲弾兵・雨
	var market := sim.add_building(0, Defs.MARKET, town.x - 8, town.y + 2, true)
	for i in 12:
		sim.add_unit(0, Defs.GRENADIER, town.center() + Vector2(i * 22 - 130, 120))
	sim.time = 200.0
	game.view.sel_building = market
	await _frames(40)
	await _save(dir, "market_rain.png")

	# マウス操作で選択して移動させる
	game.sound.start_music()
	game.save_path = "user://test_save.dat"
	game.start_defense(2)
	game.waves.next_time = 1.0
	sim = game.sim
	var tc: Sim.Building = sim.buildings[0]
	game.cam.zoom = Vector2(0.8, 0.8)
	game.place_wall(Vector2i(tc.x - 2, tc.y - 4), Vector2i(tc.x + 8, tc.y - 4))
	for b in sim.buildings:
		if b.type == Defs.WALL:
			sim._on_built(b)
			b.progress = 9.0
			b.hp = 1500.0
	await _frames(20)
	var peasant: Sim.Unit = sim.units[0]
	var at: Vector2 = get_viewport().get_canvas_transform() * peasant.pos
	await _drag(at - Vector2(120, 90), at + Vector2(120, 90), MOUSE_BUTTON_LEFT)
	_check(not game.view.selection.is_empty(), "ドラッグで選択できる (%d人)" % game.view.selection.size())
	var to := at + Vector2(260, 60)
	await _drag(to, to, MOUSE_BUTTON_RIGHT)
	var moving := 0
	for u: Sim.Unit in game.view.selection:
		if u.order != Sim.IDLE:
			moving += 1
	_check(moving > 0, "右クリックで命令できる")
	await _key(KEY_R)
	_check(game._build_type == Defs.WALL, "R キーで城壁を選べる")
	await _key(KEY_ESCAPE)
	game.speed = 3.0
	await _frames(100)
	game.speed = 1.0
	await _save(dir, "defense.png")
	await _key(KEY_F5)
	var count: int = sim.units.size()
	await _key(KEY_F9)
	_check(game.sim != sim and absi(game.sim.units.size() - count) <= 2 and game.waves != null, "F5 保存と F9 読み込み")
	game.paused = false
	game.sim.winner = 0
	await _frames(20)
	await _save(dir, "result.png")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_save.dat"))

	game.start_battle(1500, 3)
	await _frames(400)
	await _save(dir, "battle_start.png")
	sim = game.sim
	var blue: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == 0 and u.type != Defs.CANNON)
	sim.order_move(blue, Vector2.ONE * World.SIZE * 0.5 + Vector2(150, -150), Vector2.ZERO, true, 0)
	game.speed = 3.0
	await _frames(420)
	game.speed = 1.0
	await _frames(60)
	await _save(dir, "battle.png")
	game.cam.zoom = Vector2(1.4, 1.4)
	await _frames(40)
	await _save(dir, "battle_close.png")
	await _online_ui_test(dir)
	print("操作テスト: 失敗 %d" % _fails)
	get_tree().quit()


func _drag(a: Vector2, b: Vector2, button: MouseButton) -> void:
	for step: Array in [[a, true], [b, false]]:
		var m := InputEventMouseMotion.new()
		m.position = step[0]
		m.global_position = step[0]
		get_viewport().push_input(m, true)
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = step[1]
		e.position = step[0]
		e.global_position = step[0]
		get_viewport().push_input(e, true)
		await _frames(2)


func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	get_viewport().push_input(e, true)
	await _frames(3)


## 同じPCの中で2台分を直接つなぎ、同じ進行になるかを調べる
func _net_tests() -> void:
	var Net: GDScript = load("res://net.gd")
	var Lockstep: GDScript = load("res://lockstep.gd")
	var a: RefCounted = Net.new()
	var b: RefCounted = Net.new()
	var other: RefCounted = Net.new()
	a._setup("AAAAA-BBBBB", true)
	b._setup("aaaaa bbbbb", false)
	other._setup("CCCCC-DDDDD", true)
	_check(b.unseal(a.seal({"x": "y"})) == {"x": "y"}, "打ち合わせの文を暗号化して戻せる")
	_check(other.unseal(a.seal({"x": "y"})).is_empty(), "違う部屋コードでは読めない")
	var txid := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
	var reply := PackedByteArray([1, 1, 0, 12, 0x21, 0x12, 0xA4, 0x42]) + txid + PackedByteArray(
		[0, 0x20, 0, 8, 0, 1, 0x30 ^ 0x21, 0x39 ^ 0x12, 203 ^ 0x21, 0 ^ 0x12, 113 ^ 0xA4, 9 ^ 0x42])
	_check(Net.parse_stun(reply, txid) == ["203.0.113.9", 12345], "STUNの返事を読める")

	_check(Net.order_candidates([["1.1.1.1", 5], ["192.168.0.2", 5]], "1.1.1.1")[0][0] == "192.168.0.2", "同じ回線なら家の中の住所を先に試す")

	_check(Net.parse_open("open:6:ABCDEFGH23", "6") == "ABCDEFGH23" and Net.parse_open("open:5:ABCDEFGH23", "6") == "" and Net.parse_open("open:6:abc", "6") == "", "掲示板は同じ版の正しい部屋だけを読む")
	_four_tests()
	_bot_tests()

	# 公開サーバーを使わずに、PC内の住所で直接つなぐ
	a.is_host = true
	for n: RefCounted in [a, b]:
		n._conn = ENetConnection.new()
		n._conn.create_host_bound("127.0.0.1", 0, 8, 2)
		n.state = "punching"
	b._candidates = [["127.0.0.1", a._conn.get_local_port()]]
	b._try_next(false)
	for i in 300:
		a._enet_step()
		b._enet_step()
		if a.guest_count() == 1 and b.state == "connected":
			break
		OS.delay_msec(5)
	_check(a.guest_count() == 1 and b.state == "connected", "2台が直接つながる")
	a.lock()

	var sims: Array = []
	var steps: Array = []
	for t in 2:
		var s := Sim.new()
		s.setup_campaign(5, 5000)
		sims.append(s)
		var l: RefCounted = Lockstep.new()
		l.setup(s, [a, b][t], t)
		steps.append(l)
	for t in 2:
		var s: Sim = sims[t]
		var mine: Array = s.units.filter(func(u: Sim.Unit) -> bool: return u.team == t).map(func(u: Sim.Unit) -> int: return u.id)
		var town: Sim.Building = s.buildings[t]
		steps[t].issue(["gather", mine.slice(0, 8), s.world.find_resource(town.center(), World.TREE, 40)])
		steps[t].issue(["train", town.id, Defs.PEASANT, 5])
		steps[t].issue(["move", mine.slice(8), town.center() + Vector2(150, 200), Vector2.ZERO, false, -1])
	_pump(steps, 400)
	_check(steps[0].turn == 400 and sims[0].checksum() == sims[1].checksum(), "2台の状態が同じまま進む (%d/%dターン)" % [steps[0].turn, steps[1].turn])
	_check(sims[0].pop[0] > 18 and sims[0].pop[1] > 18, "両方の命令が反映される %s" % str(sims[0].pop))
	_check(steps[0].resyncs == 0, "食い違いが起きない")
	sims[1].stock[0][Defs.WOOD] += 7  # わざと食い違わせる
	_pump(steps, 500)
	_check(steps[1].resyncs == 1 and sims[0].checksum() == sims[1].checksum(), "食い違っても自動で合わせ直す")
	b.close()
	for i in 200:
		a._enet_step()
		if a.state == "closed":
			break
		OS.delay_msec(5)
	_check(a.state == "closed", "切断が相手に分かる")
	a.close()


## 4つの国: 拠点の行き来、滅亡と勝敗、4台の同期と途中退出
func _four_tests() -> void:
	var four := Sim.new()
	four.setup_campaign(3, 1500, 4)
	var linked := true
	for t in range(1, 4):
		var s := four.world.starts[t]
		var a0 := four.world.starts[0]
		var dist := four.world.field_to(four.world.idx(s.x, s.y + 4))
		linked = linked and dist[four.world.idx(a0.x, a0.y + 4)] < (1 << 28)
		four.world.budget = 3
	_check(linked and four.pop == [18, 18, 18, 18], "4つの国の地図: 拠点がつながり、農民が18人ずついる")
	for t in [1, 2]:
		four.damage_building(four.buildings[t], 1e9, 0)
	_run(four, 1.1)
	_check(four.out == [false, true, true, false] and four.winner < 0 and four.pop[1] == 0, "町を失った国は消え、残りで続く")
	four.damage_building(four.building_by_id(four.buildings.filter(func(b: Sim.Building) -> bool: return b.team == 3)[0].id), 1e9, 0)
	_run(four, 1.1)
	_check(four.winner == 0, "最後に残った国が勝ち")

	var Net: GDScript = load("res://net.gd")
	var Lockstep: GDScript = load("res://lockstep.gd")
	var nets: Array = []
	for i in 4:
		var n: RefCounted = Net.new()
		n.is_host = i == 0
		n._conn = ENetConnection.new()
		n._conn.create_host_bound("127.0.0.1", 0, 8, 2)
		n.state = "signaling"
		nets.append(n)
	for i in range(1, 4):
		nets[i].state = "punching"
		nets[i]._candidates = [["127.0.0.1", nets[0]._conn.get_local_port()]]
		nets[i]._try_next(false)
		for k in 300:
			for n: RefCounted in nets:
				n._enet_step()
			if nets[0].guest_count() == i:
				break
			OS.delay_msec(5)
	_check(nets[0].guest_count() == 3, "参加者3人が同じ部屋につながる")
	nets[0].lock()
	var sims: Array = []
	var steps: Array = []
	for t in 4:
		var s := Sim.new()
		s.setup_campaign(5, 5000, 4)
		sims.append(s)
		var l: RefCounted = Lockstep.new()
		l.setup(s, nets[t], t, 4)
		steps.append(l)
	for t in 4:
		var s: Sim = sims[t]
		var town: Sim.Building = s.buildings[t]
		steps[t].issue(["train", town.id, Defs.PEASANT, 3])
	_pump(steps, 300)
	var sums: Array = sims.map(func(s: Sim) -> int: return s.checksum())
	_check(steps[0].turn == 300 and sums.count(sums[0]) == 4 and steps[0].resyncs == 0, "4台の状態が同じまま進む (%dターン)" % steps[0].turn)
	_check(range(4).all(func(t: int) -> bool: return sims[0].pop[t] > 18), "4人全員の命令が反映される %s" % str(sims[0].pop))
	nets[2].close()
	steps.remove_at(2)
	sims.remove_at(2)
	for i in 400:
		for l: RefCounted in steps:
			l.update(Sim.DT)
		if steps[0].turn >= 450 and steps[1].turn >= 450 and steps[2].turn >= 450:
			break
		OS.delay_msec(2)
	_pump(steps, 500)
	sums = sims.map(func(s: Sim) -> int: return s.checksum())
	_check(steps[0].turn == 500 and sums.count(sums[0]) == 3, "1人抜けても残り3人で続く (%dターン)" % steps[0].turn)
	for n: RefCounted in nets:
		n.close()


## コンピューターを混ぜた2人対戦: 食い違いを直した後も同じに進む
func _bot_tests() -> void:
	var Net: GDScript = load("res://net.gd")
	var Lockstep: GDScript = load("res://lockstep.gd")
	var a: RefCounted = Net.new()
	var b: RefCounted = Net.new()
	a.is_host = true
	for n: RefCounted in [a, b]:
		n._conn = ENetConnection.new()
		n._conn.create_host_bound("127.0.0.1", 0, 8, 2)
		n.state = "punching"
	b._candidates = [["127.0.0.1", a._conn.get_local_port()]]
	b._try_next(false)
	for i in 300:
		a._enet_step()
		b._enet_step()
		if a.guest_count() == 1 and b.state == "connected":
			break
		OS.delay_msec(5)
	a.lock()
	for battle: bool in [false, true]:
		var sims: Array = []
		var steps: Array = []
		for t in 2:
			var s := Sim.new()
			if battle:
				s.setup_battle(6, 150, 4)
			else:
				s.setup_campaign(6, 5000, 4)
			sims.append(s)
			var l: RefCounted = Lockstep.new()
			l.setup(s, [a, b][t], t)
			l.bots = game.make_ais_for(s, [2, 3], 2, battle)
			steps.append(l)
		var before: int = sims[0].units.size()
		var from: Vector2 = sims[0].units.filter(func(u: Sim.Unit) -> bool: return u.team == 2)[0].pos
		_pump(steps, 300)
		sims[1].stock[0][Defs.WOOD] += 7
		_pump(steps, 700)
		var acted: bool = sims[0].buildings.size() > 4 or sims[0].units.size() > before
		if battle:
			acted = sims[0].units.filter(func(u: Sim.Unit) -> bool: return u.team == 2)[0].pos.distance_to(from) > 100.0
		var label := "大会戦" if battle else "国づくり"
		_check(acted, "%s: コンピューターの国が動く" % label)
		_check(steps[1].resyncs == 1 and sims[0].checksum() == sims[1].checksum(), "%s: コンピューター入りでも2台が同じまま進む" % label)
	b.close()
	a.close()


func _pump(steps: Array, until: int) -> void:
	for i in 4000:
		var done := true
		for l: RefCounted in steps:
			if l.turn < until:
				done = false
				l.update(Sim.DT)
			else:
				l.net.poll(Sim.DT)
		if done:
			return
		OS.delay_msec(1)


## 本物の公開サーバーを通して2台分をつなぐ (-- --nettest)
func _online_test() -> void:
	var Net: GDScript = load("res://net.gd")
	var a: RefCounted = Net.new()
	var b: RefCounted = Net.new()
	var code: String = Net.new_code()
	a.tag = "test%d" % (randi() % 100000)
	b.tag = a.tag
	a.open = true
	a.host(code)
	for i in 300:  # 部屋ができて掲示されるまで
		await get_tree().process_frame
		a.poll(get_process_delta_time())
	b.find()
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 45000:
		await get_tree().process_frame
		a.poll(get_process_delta_time())
		b.poll(get_process_delta_time())
		if (a.guest_count() == 1 and b.state == "connected") or a.state == "failed" or b.state == "failed":
			break
	print("  部屋を作った側: %s / %s / 外の住所を取得 %s" % [a.state, a.status, a.public_found])
	print("  参加した側: %s / %s / 外の住所を取得 %s" % [b.state, b.status, b.public_found])
	_check(a.guest_count() == 1 and b.state == "connected", "公開サーバーで打ち合わせて直接つながる (%.1f秒)" % ((Time.get_ticks_msec() - start) / 1000.0))
	a.lock()
	b.send(["x", 1])
	for i in 100:
		await get_tree().process_frame
		a.poll(0.016)
		b.poll(0.016)
		if not a.inbox.is_empty():
			break
	_check(a.inbox == [[1, ["x", 1]]], "つないだ道でデータが届く")
	b.close()
	a.close()
	print("RESULT: %s" % ("OK" if _fails == 0 else "NG"))
	get_tree().quit(1 if _fails > 0 else 0)


## 対戦画面を実際に動かす。相手役は画面なしのもう1台分
func _online_ui_test(dir: String) -> void:
	game.show_lobby()
	await _frames(30)
	await _save(dir, "lobby.png")
	var Net: GDScript = load("res://net.gd")
	var a: RefCounted = Net.new()
	var b: RefCounted = Net.new()
	a.is_host = true
	for n: RefCounted in [a, b]:
		n._conn = ENetConnection.new()
		n._conn.create_host_bound("127.0.0.1", 0, 8, 2)
		n.state = "punching"
	b._candidates = [["127.0.0.1", a._conn.get_local_port()]]
	b._try_next(false)
	for i in 300:
		a._enet_step()
		b._enet_step()
		if a.guest_count() == 1 and b.state == "connected":
			break
		OS.delay_msec(5)
	a.lock()
	# 画面のある側が「参加した人」(紅)になる
	var config := {"version": game.NET_VERSION, "mode": 0, "seed": 4, "peace": 300.0, "res": 1500, "you": 1, "players": 2, "teams": 2, "level": 1}
	var peer_sim := Sim.new()
	peer_sim.peace = 300.0
	peer_sim.setup_campaign(4, 1500)
	var peer: RefCounted = load("res://lockstep.gd").new()
	peer.setup(peer_sim, a, 0)
	game.start_online(config, b)
	await _play(peer, 30)
	var sim: Sim = game.sim
	var mine: Array = sim.units.filter(func(u: Sim.Unit) -> bool: return u.team == 1)
	var at: Vector2 = get_viewport().get_canvas_transform() * (mine[0].pos as Vector2)
	await _drag(at - Vector2(150, 110), at + Vector2(150, 110), MOUSE_BUTTON_LEFT)
	_check(game.view.selection.size() > 0 and game.view.selection.keys()[0].team == 1, "参加した人は紅の部隊を選べる (%d人)" % game.view.selection.size())
	var goal := at + Vector2(-250, 40)
	await _drag(goal, goal, MOUSE_BUTTON_RIGHT)
	await _play(peer, 60)
	var moved := 0
	for u in peer_sim.units:
		if u.team == 1 and u.pos.distance_to(u.prev) > 0.1:
			moved += 1
	_check(moved > 0, "命令が相手のゲームにも反映される (%d人が移動中)" % moved)
	_check(game.online.resyncs == 0 and peer.resyncs == 0, "画面を動かしても食い違わない")
	await _save(dir, "online.png")
	a.close()
	await _frames(60)
	await _touch_test(dir)


## 指の操作と4つの国の画面
func _touch_test(dir: String) -> void:
	game.touch = true
	get_window().content_scale_factor = 1.25
	game.show_menu()
	await _frames(20)
	await _save(dir, "touch_menu.png")
	game.show_lobby()
	await _frames(20)
	await _save(dir, "touch_lobby.png")
	game.start_campaign(1)
	game.ais.clear()
	await _frames(20)
	var sim: Sim = game.sim
	var first: Sim.Unit = sim.units[0]
	var screen := func(p: Vector2) -> Vector2: return get_viewport().get_canvas_transform() * p
	await _tap(screen.call(first.pos + Vector2(0, -8)))
	_check(game.view.selection.size() == 1, "タップで1人選べる")
	var goal: Vector2 = sim.world.nearest_open(first.pos + Vector2(-200, 60))
	await _tap(screen.call(goal))
	await _frames(5)
	_check(game.view.selection.keys()[0].order == Sim.MOVE, "選んでから地面をタップで移動")
	var cam_before: Vector2 = game.cam.position
	await _finger(0, Vector2(500, 300), true)
	await _slide(0, Vector2(500, 300), Vector2(400, 260))
	await _finger(0, Vector2(400, 260), false)
	_check(game.cam.position.distance_to(cam_before) > 50.0, "指でなぞると画面が動く")
	var zoom_before: float = game.cam.zoom.x
	await _finger(0, Vector2(400, 300), true)
	await _finger(1, Vector2(600, 300), true)
	await _slide(1, Vector2(600, 300), Vector2(750, 300))
	await _finger(1, Vector2(750, 300), false)
	await _finger(0, Vector2(400, 300), false)
	_check(game.cam.zoom.x > zoom_before * 1.2, "2本指で拡大できる")
	game.cam.zoom = Vector2.ONE
	game.cam.position = sim.world.center(sim.world.starts[0].x, sim.world.starts[0].y)
	await _frames(5)
	game.cancel()
	game.box_mode = true
	await _finger(0, Vector2(420, 60), true)
	await _slide(0, Vector2(420, 60), Vector2(900, 420))
	await _finger(0, Vector2(900, 420), false)
	_check(game.view.selection.size() > 5, "範囲選択でまとめて選べる (%d人)" % game.view.selection.size())
	await _save(dir, "touch_game.png")
	var town: Sim.Building = sim.buildings[0]
	sim.stock[0][Defs.FOOD] = 99999
	game.many = true
	game.train(town, Defs.PEASANT)
	await _frames(20)
	_check(town.queue.size() >= 10, "「まとめて」でまとめて訓練できる %s" % str(town.queue))
	game.many = false
	game.start_online({"version": game.NET_VERSION, "mode": 1, "seed": 9, "peace": 0.0, "res": 1500, "you": 1, "players": 2, "teams": 4, "level": 2}, load("res://net.gd").new())
	game.cam.zoom = Vector2(0.3, 0.3)
	game.cam.position = Vector2.ONE * World.SIZE * 0.5
	await _frames(40)
	await _save(dir, "four.png")
	# 一人で4国: メニューの設定から始めて、敵の3国が働き出す
	game.touch = false
	get_window().content_scale_factor = 1.0
	game.show_menu()
	await _frames(20)
	await _save(dir, "menu4.png")
	game._countries = 2
	game.start_campaign(8)
	await _frames(240)
	_check(game.sim.teams == 4 and game.ais.size() == 3, "メニューの設定で敵が3国になる")
	_check(range(1, 4).all(func(t: int) -> bool: return game.sim.units.any(func(u: Sim.Unit) -> bool: return u.team == t and u.order != Sim.IDLE)), "敵の3国がそれぞれ働き出す")
	game.save_path = "user://test_save.bin"
	game.save_game()
	game.load_game()
	_check(game.ais.size() == 3 and game.ais[2].team == 3, "4国の戦いを保存して読み込める")
	game.paused = false  # 読み込んだ直後は止まっている
	game.sim.damage_building(game.sim.buildings[0], 1e9, 1)
	await _frames(90)
	_check(game.sim.out[0] and game._over_shown, "自分の国が滅んだら敗北の画面になる")
	await _save(dir, "beaten.png")
	game.start_battle(1500, 3)
	await _frames(120)
	_check(game.sim.teams == 4 and game.sim.units.size() < 3200, "大会戦も4国に分かれる (%d人)" % game.sim.units.size())
	await _save(dir, "battle4.png")


func _finger(index: int, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = at
	e.pressed = down
	get_viewport().push_input(e, true)
	await _frames(2)


func _slide(index: int, from: Vector2, to: Vector2) -> void:
	for i in range(1, 6):
		var e := InputEventScreenDrag.new()
		e.index = index
		e.position = from.lerp(to, i / 5.0)
		get_viewport().push_input(e, true)
		await _frames(1)


func _tap(at: Vector2) -> void:
	await _finger(0, at, true)
	await _finger(0, at, false)


func _play(peer: RefCounted, frames: int) -> void:
	for i in frames:
		peer.update(get_process_delta_time())
		await get_tree().process_frame
