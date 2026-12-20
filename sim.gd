extends RefCounted
## ゲーム本体の進行(部隊・建物・経済・戦闘)。画面表示には依存しない。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")

const DT := 0.05
const CELL := 96.0
const GRID := 64  # World.SIZE / CELL

enum { IDLE, MOVE, AMOVE, ATTACK, HOLD, GATHER, RETURN, BUILD, MINING }


class Unit:
	var id := 0
	var team := 0
	var type := 0
	var pos := Vector2.ZERO
	var prev := Vector2.ZERO
	var hp := 1.0
	var order := 0
	var goal := Vector2.ZERO    # 移動先(整列位置)
	var anchor := Vector2.ZERO  # 経路計算に使う部隊共通の目的地
	var speed := 50.0
	var target: Unit = null
	var tbuild: Building = null # 攻撃・建築・採掘の相手
	var cool := 0.0
	var think := 0.0
	var res_kind := -1          # 採集中のタイル種類
	var res_tile := -1
	var carry := 0
	var carry_res := 0
	var work := 0.0
	var dead := false
	var hidden := false         # 鉱山の中
	var face := 1.0
	var moving := false
	var formed := false
	var flash := 0.0
	var wp := Vector2.ZERO
	var wp_t := 0.0


class Building:
	var id := 0
	var team := 0
	var type := 0
	var x := 0
	var y := 0
	var w := 1
	var h := 1
	var hp := 1.0
	var progress := 0.0
	var done := false
	var queue: Array[int] = []
	var train_t := 0.0
	var endless := -1
	var rally := Vector2.ZERO
	var miners: Array = []
	var res := -1
	var cool := 0.0
	var dead := false

	func center() -> Vector2:
		return Vector2((x + w * 0.5) * World.TS, (y + h * 0.5) * World.TS)

	func dist(p: Vector2) -> float:
		var dx := maxf(maxf(x * World.TS - p.x, p.x - (x + w) * World.TS), 0.0)
		var dy := maxf(maxf(y * World.TS - p.y, p.y - (y + h) * World.TS), 0.0)
		return sqrt(dx * dx + dy * dy)


var world := World.new()
var units: Array[Unit] = []
var buildings: Array[Building] = []
var stock: Array = []          # stock[team][res]
var upgrades: Array = []       # upgrades[team][kind]
var teams := 2                 # 国の数 (2〜4)
var out := [false, false, false, false]  # 滅んだ国
var lost := [0, 0, 0, 0]       # 失った兵と農民
var pop := [0, 0, 0, 0]
var pop_cap := [0, 0, 0, 0]
var starving := [false, false, false, false]
var unpaid := [false, false, false, false]
var no_powder := [false, false, false, false]
var kills := [0, 0, 0, 0]
var time := 0.0
var peace := 0.0
var rng := RandomNumberGenerator.new()
var events: Array = []         # 表示・音のための出来事
var balls: Array = []          # 飛んでいる砲弾
var next_id := 1
var economy := true            # false なら会戦モード(維持費なし)
var paused := false            # 対戦で一時停止中
var defense := false           # 防衛戦(敵は建物を持たない)
var peak := [0, 0, 0, 0]       # 兵の最大数
var winner := -1

var _cells: Array = [[], [], [], []]
var _used: Array = [[], [], [], []]
var _second := 0.0
var _drain := [[0.0, 0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
	[0.0, 0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]]


func _init() -> void:
	for t in Defs.MAX_TEAMS:
		stock.append([0, 0, 0, 0, 0, 0])
		upgrades.append([0, 0, 0])
		var a: Array = _cells[t]
		a.resize(GRID * GRID)
		for i in GRID * GRID:
			a[i] = []


func setup_campaign(seed_value: int, start_res: int, players := 2) -> void:
	teams = players
	rng.seed = seed_value
	world.generate(seed_value, false, players)
	for t in teams:
		for r in 6:
			stock[t][r] = start_res if r < 4 else start_res / 3
		var s := world.starts[t]
		var dir := 1 if s.y > World.N / 2 else -1
		var town := add_building(t, Defs.TOWN, s.x - 2, s.y - 2, true)
		for i in 18:
			var p := town.center() + Vector2((i % 6 - 2.5) * 30.0, (130.0 + (i / 6) * 28.0) * -dir)
			add_unit(t, Defs.PEASANT, p)
	_recount()


func setup_battle(seed_value: int, per_side: int, players := 2) -> void:
	teams = players
	rng.seed = seed_value
	economy = false
	world.generate(seed_value, true, players)
	const DIRS: Array[Vector2] = [Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(-1, -1)]
	var far := 520.0 if players == 2 else 950.0
	var width := 50 if players == 2 else 30
	for t in teams:
		for r in 6:
			stock[t][r] = 999999
		var fwd := DIRS[t].normalized()
		var mid := Vector2(World.SIZE * 0.5, World.SIZE * 0.5) - fwd * far
		var side := fwd.orthogonal()
		var wing := 620.0 if players == 2 else 420.0
		var groups := [[Defs.MUSKET, 0.40, 0.0, 0.0], [Defs.PIKE, 0.34, -170.0, 0.0],
			[Defs.CAVALRY, 0.08, -60.0, wing], [Defs.CAVALRY, 0.08, -60.0, -wing]]
		for g: Array in groups:
			var n := int(per_side * g[1])
			var cols := width if g[1] > 0.2 else 10
			for i in n:
				var off: Vector2 = side * ((i % cols - cols * 0.5) * 19.0 + g[3]) + fwd * (g[2] - (i / cols) * 19.0)
				add_unit(t, g[0], world.nearest_open(mid + off))
		for i in 8:
			add_unit(t, Defs.CANNON, world.nearest_open(mid - fwd * 300.0 + side * (i - 3.5) * 110.0))
		for i in 8:
			add_unit(t, Defs.OFFICER, world.nearest_open(mid + fwd * 30.0 + side * (i - 3.5) * 120.0))
			add_unit(t, Defs.DRUMMER, world.nearest_open(mid + fwd * 30.0 + side * ((i - 3.5) * 120.0 + 24.0)))
	for u in units:
		u.formed = u.type == Defs.MUSKET or u.type == Defs.PIKE
	_recount()


func add_unit(team: int, type: int, p: Vector2) -> Unit:
	var u := Unit.new()
	u.id = next_id
	next_id += 1
	u.team = team
	u.type = type
	u.pos = p
	u.prev = p
	u.goal = p
	u.anchor = p
	u.hp = Defs.UNITS[type]["hp"]
	u.speed = Defs.UNITS[type]["speed"]
	u.face = 1.0 if team % 2 == 0 else -1.0
	u.think = rng.randf() * 0.5
	units.append(u)
	pop[team] += 1
	return u


func add_building(team: int, type: int, x: int, y: int, done := false) -> Building:
	var d: Dictionary = Defs.BUILDINGS[type]
	var b := Building.new()
	b.id = next_id
	next_id += 1
	b.team = team
	b.type = type
	b.x = x
	b.y = y
	b.w = d["w"]
	b.h = d["h"]
	b.done = done
	b.progress = d["work"] if done else 0.0
	b.hp = d["hp"] if done else d["hp"] * 0.1
	if type == Defs.MINE:
		b.res = world.deposit_res.get(world.idx(x, y), Defs.GOLD)
	for dy in b.h:
		for dx in b.w:
			var i := world.idx(x + dx, y + dy)
			world.occupied[i] = b.id
			if world.tiles[i] == World.FIELD:
				world.tiles[i] = World.GRASS
	world.version += 1
	buildings.append(b)
	b.rally = b.center() + Vector2(0, (b.h * 0.5 + 1.5) * World.TS)
	# 足元にいる味方を外へ出す
	for u in units:
		if not u.dead and b.dist(u.pos) <= 0.0:
			u.pos = world.nearest_open(u.pos)
			u.prev = u.pos
	if done:
		_on_built(b)
	return b


func _on_built(b: Building) -> void:
	b.done = true
	if b.type == Defs.MILL:
		# 周りに畑を作る
		for y in range(b.y - 3, b.y + b.h + 3):
			for x in range(b.x - 3, b.x + b.w + 3):
				if world.inside(x, y) and world.tiles[world.idx(x, y)] == World.GRASS and world.occupied[world.idx(x, y)] == 0:
					world.tiles[world.idx(x, y)] = World.FIELD
		events.append(["ground", b.x - 3, b.y - 3, b.w + 6, b.h + 6])


## 建物を置けるなら置いて代金を払う。失敗なら null
func place(team: int, type: int, x: int, y: int) -> Building:
	var d: Dictionary = Defs.BUILDINGS[type]
	if type == Defs.MINE:
		var dep := world.deposit_at(x, y)
		if dep < 0:
			return null
		x = dep % World.N
		y = dep / World.N
		for dy in 2:
			for dx in 2:
				if world.occupied[world.idx(x + dx, y + dy)] != 0:
					return null
	elif not world.can_place(x, y, d["w"], d["h"]):
		return null
	if not pay(team, d["cost"]):
		return null
	return add_building(team, type, x, y)


func pay(team: int, cost: Array) -> bool:
	for r in 6:
		if stock[team][r] < cost[r]:
			return false
	for r in 6:
		stock[team][r] -= cost[r]
	return true


func enqueue(b: Building, type: int, n: int) -> int:
	var added := 0
	for i in n:
		if b.queue.size() >= 200 or not pay(b.team, Defs.UNITS[type]["cost"]):
			break
		b.queue.append(type)
		added += 1
	return added


## 市場で資源と金を交換する。できた回数を返す
func trade(team: int, res: int, sell: bool, lots: int) -> int:
	var done := 0
	for i in lots:
		var from := res if sell else Defs.GOLD
		var need := Defs.TRADE_LOT if sell else Defs.BUY_GOLD
		if stock[team][from] < need:
			break
		stock[team][from] -= need
		stock[team][Defs.GOLD if sell else res] += Defs.SELL_GOLD if sell else Defs.TRADE_LOT
		done += 1
	return done


func raining() -> bool:
	return fmod(time, Defs.WEATHER_CYCLE) >= Defs.RAIN_FROM


func research(team: int, kind: int) -> bool:
	var level: int = upgrades[team][kind]
	if level >= Defs.UPGRADE_MAX:
		return false
	var cost: Array = []
	for c: int in Defs.UPGRADES[kind]["cost"]:
		cost.append(c * (level + 1))
	if not pay(team, cost):
		return false
	upgrades[team][kind] += 1
	return true


# ───────────── 命令 ─────────────

func order_move(list: Array, dest: Vector2, facing := Vector2.ZERO, attack := false, shape := -1) -> void:
	var movers: Array[Unit] = []
	for u: Unit in list:
		if not u.dead and not u.hidden:
			movers.append(u)
	if movers.is_empty():
		return
	var mid := Vector2.ZERO
	for u in movers:
		mid += u.pos
	mid /= movers.size()
	if facing == Vector2.ZERO:
		facing = (dest - mid).normalized()
		if facing == Vector2.ZERO:
			facing = Vector2(1, 0)
	var side := facing.orthogonal()
	var n := movers.size()
	var formed := shape >= 0 and can_form(movers)
	var cols := int(ceil(sqrt(n * 2.0)))
	if formed:
		cols = [int(ceil(sqrt(n * 5.0))), maxi(4, int(ceil(sqrt(n / 4.0)))), int(ceil(sqrt(n)))][shape]
	cols = clampi(cols, 1, 80)
	var rows := int(ceil(float(n) / cols))
	# 前列には指揮官と槍、その後ろに銃、最後に大砲
	const RANK: Array[int] = [5, 1, 2, 3, 6, 0, 0, 3, 2]
	movers.sort_custom(func(a: Unit, b: Unit) -> bool:
		if RANK[a.type] != RANK[b.type]:
			return RANK[a.type] < RANK[b.type]
		return a.pos.dot(facing) > b.pos.dot(facing))
	var slow := 1e9
	for u in movers:
		slow = minf(slow, Defs.UNITS[u.type]["speed"])
	var gap := 19.0 if formed else 24.0
	for r in rows:
		var row := movers.slice(r * cols, mini(n, (r + 1) * cols))
		row.sort_custom(func(a: Unit, b: Unit) -> bool: return a.pos.dot(side) < b.pos.dot(side))
		for c in row.size():
			var u: Unit = row[c]
			var g := gap * (2.2 if u.type == Defs.CANNON else (1.3 if Defs.mounted(u.type) else 1.0))
			var off := side * ((c - (row.size() - 1) * 0.5) * g) - facing * ((r - (rows - 1) * 0.5) * g)
			u.goal = (dest + off).clamp(Vector2(8, 8), Vector2(World.SIZE - 8, World.SIZE - 8))
			if not world.passable(u.goal):
				u.goal = world.nearest_open(u.goal)
			u.anchor = dest
			u.order = AMOVE if attack else MOVE
			u.speed = slow if formed else Defs.UNITS[u.type]["speed"]
			u.formed = formed
			u.target = null
			u.tbuild = null
			u.res_kind = -1
			u.wp_t = 0.0


func can_form(list: Array) -> bool:
	var officer := false
	var drummer := false
	var soldiers := 0
	for u: Unit in list:
		if u.type == Defs.OFFICER:
			officer = true
		elif u.type == Defs.DRUMMER:
			drummer = true
		elif u.type == Defs.PIKE or u.type == Defs.MUSKET:
			soldiers += 1
	return officer and drummer and soldiers >= 15


func order_attack(list: Array, enemy: Unit) -> void:
	for u: Unit in list:
		if u.dead or u.hidden:
			continue
		u.order = ATTACK
		u.target = enemy
		u.tbuild = null
		u.res_kind = -1


func order_attack_building(list: Array, b: Building) -> void:
	for u: Unit in list:
		if u.dead or u.hidden:
			continue
		u.order = ATTACK
		u.target = null
		u.tbuild = b
		u.res_kind = -1


func order_stop(list: Array, hold: bool) -> void:
	for u: Unit in list:
		if u.dead or u.hidden:
			continue
		u.order = HOLD if hold else IDLE
		u.target = null
		u.tbuild = null
		u.goal = u.pos
		u.res_kind = -1


func order_gather(list: Array, tile: int) -> void:
	var kind := world.tiles[tile]
	for u: Unit in list:
		if u.dead or u.hidden or u.type != Defs.PEASANT:
			continue
		u.order = GATHER
		u.res_kind = kind
		u.res_tile = _spread_tile(tile, kind)
		u.target = null
		u.tbuild = null


func _spread_tile(tile: int, kind: int) -> int:
	# 同じ場所に集中しないよう、近くの別のタイルを選ぶ
	for i in 6:
		var x := tile % World.N + rng.randi_range(-2, 2)
		var y := tile / World.N + rng.randi_range(-2, 2)
		if world.inside(x, y) and world.tiles[world.idx(x, y)] == kind and (kind == World.FIELD or world._has_open_neighbor(x, y)):
			return world.idx(x, y)
	return tile


## 自分の建物への命令(建築・修理・採掘)
func order_work(list: Array, b: Building) -> void:
	for u: Unit in list:
		if u.dead or u.hidden or u.type != Defs.PEASANT:
			continue
		u.target = null
		u.tbuild = b
		u.res_kind = -1
		if b.done and b.type == Defs.MINE and b.hp >= Defs.BUILDINGS[b.type]["hp"]:
			u.order = MINING
		elif b.done and b.type == Defs.MILL and b.hp >= Defs.BUILDINGS[b.type]["hp"]:
			var t := world.find_resource(b.center(), World.FIELD, 6)
			if t >= 0:
				order_gather([u], t)
		else:
			u.order = BUILD


func leave_mine(b: Building, n: int) -> void:
	for i in n:
		if b.miners.is_empty():
			return
		var u: Unit = b.miners.pop_back()
		u.hidden = false
		u.order = IDLE
		u.tbuild = null
		u.pos = world.nearest_open(b.center() + Vector2(rng.randf_range(-40, 40), 60))
		u.prev = u.pos


# ───────────── プレイヤーの命令 ─────────────
# 画面の操作はすべて「命令の配列」にしてここを通る。対戦では同じ命令を2台で実行する。

func apply(team: int, c: Array) -> int:
	match str(c[0]):
		"move":
			order_move(_own_units(team, c[1]), c[2], c[3], c[4], clampi(c[5], -1, 2))
		"attack_unit":
			for u in units:
				if u.id == c[2] and u.team != team and not u.dead:
					order_attack(_own_units(team, c[1]), u)
					break
		"attack_building":
			var b := building_by_id(c[2])
			if b != null and b.team != team:
				order_attack_building(_own_units(team, c[1]), b)
		"work":
			var b := building_by_id(c[2])
			if b != null and b.team == team:
				order_work(_own_units(team, c[1]), b)
		"gather":
			if c[2] >= 0 and c[2] < World.N * World.N:
				order_gather(_own_units(team, c[1]), c[2])
		"stop":
			order_stop(_own_units(team, c[1]), c[2])
		"place":
			if c[1] >= 0 and c[1] < Defs.BUILDINGS.size():
				var b := place(team, c[1], c[2], c[3])
				if b != null:
					order_work(_own_units(team, c[4]), b)
					return 1
		"wall":
			return _place_wall(team, c[1], c[2], _own_units(team, c[3]))
		"train":
			var b := building_by_id(c[1])
			if b != null and b.team == team and b.done and c[2] in Defs.BUILDINGS[b.type]["trains"]:
				return enqueue(b, c[2], clampi(c[3], 1, 20))
		"endless":
			var b := building_by_id(c[1])
			if b != null and b.team == team and c[2] in Defs.BUILDINGS[b.type]["trains"]:
				b.endless = -1 if b.endless == c[2] else int(c[2])
		"cancel":
			var b := building_by_id(c[1])
			if b != null and b.team == team:
				for type in b.queue:
					var cost: Array = Defs.UNITS[type]["cost"]
					for r in 6:
						stock[team][r] += cost[r]
				b.queue.clear()
				b.endless = -1
				b.train_t = 0.0
		"research":
			if c[1] >= 0 and c[1] < 3:
				return 1 if research(team, c[1]) else 0
		"leave":
			var b := building_by_id(c[1])
			if b != null and b.team == team:
				leave_mine(b, clampi(c[2], 1, 15))
		"rally":
			var b := building_by_id(c[1])
			if b != null and b.team == team:
				b.rally = c[2]
		"trade":
			var b := building_by_id(c[1])
			if b != null and b.team == team and b.done and b.type == Defs.MARKET and c[2] in Defs.TRADABLE:
				return trade(team, c[2], c[3], clampi(c[4], 1, 5))
		"pause":
			paused = not paused
	return 0


func _own_units(team: int, ids: Array) -> Array:
	var wanted := {}
	for id: int in ids:
		wanted[id] = true
	return units.filter(func(u: Unit) -> bool: return wanted.has(u.id) and u.team == team and not u.dead)


func building_by_id(id: int) -> Building:
	for b in buildings:
		if b.id == id and not b.dead:
			return b
	return null


## 始点から終点まで城壁を並べる(斜めにすり抜けられないよう階段状に)
func _place_wall(team: int, a: Vector2i, b: Vector2i, workers: Array) -> int:
	var cells: Array[Vector2i] = [a]
	var p := a
	while p != b and cells.size() < 100:
		var line := Vector2(b - a)
		var next_x := p + Vector2i(signi(b.x - p.x), 0)
		var next_y := p + Vector2i(0, signi(b.y - p.y))
		if next_x == p:
			p = next_y
		elif next_y == p:
			p = next_x
		elif absf(line.cross(Vector2(next_x - a))) <= absf(line.cross(Vector2(next_y - a))):
			p = next_x
		else:
			p = next_y
		cells.append(p)
	var first: Building = null
	var count := 0
	for c in cells:
		var built := place(team, Defs.WALL, c.x, c.y)
		if built != null:
			count += 1
			if first == null:
				first = built
	if first != null:
		order_work(workers, first)
	return count


## 2台の状態が同じかを調べるための値
func checksum() -> int:
	var v: Array = [int(time * 20.0), stock, pop, rng.state, buildings.size()]
	for u in units:
		if not u.dead:
			v.append(u.id)
			v.append(u.pos)
			v.append(u.hp)
	for b in buildings:
		v.append(b.hp)
	return hash(var_to_bytes(v))


# ───────────── 進行 ─────────────

func step() -> void:
	time += DT
	world.budget = 2
	world.clock = int(time * 1000.0)
	_rebuild_grid()
	for u in units:
		u.prev = u.pos
		if u.dead or u.hidden:
			continue
		_unit_step(u)
	_balls_step()
	for b in buildings:
		if not b.dead:
			_building_step(b)
	_second += DT
	if _second >= 1.0:
		_second -= 1.0
		_every_second()


func _cell(p: Vector2) -> int:
	return clampi(int(p.y / CELL), 0, GRID - 1) * GRID + clampi(int(p.x / CELL), 0, GRID - 1)


func _rebuild_grid() -> void:
	for t in Defs.MAX_TEAMS:
		var cells: Array = _cells[t]
		for i: int in _used[t]:
			cells[i].clear()
		_used[t].clear()
	for u in units:
		if u.dead or u.hidden:
			continue
		var c := _cell(u.pos)
		var a: Array = _cells[u.team][c]
		if a.is_empty():
			_used[u.team].append(c)
		a.append(u)


func nearest_unit(p: Vector2, team: int, radius: float) -> Unit:
	var best: Unit = null
	var best_d := radius * radius
	var cx := clampi(int(p.x / CELL), 0, GRID - 1)
	var cy := clampi(int(p.y / CELL), 0, GRID - 1)
	var rings := int(ceil(radius / CELL))
	var cells: Array = _cells[team]
	for r in rings + 1:
		if best != null and (r - 1) * CELL * (r - 1) * CELL > best_d:
			break
		for y in range(cy - r, cy + r + 1):
			if y < 0 or y >= GRID:
				continue
			var edge := y == cy - r or y == cy + r
			var x := cx - r
			while x <= cx + r:
				if x >= 0 and x < GRID:
					var list: Array = cells[y * GRID + x]
					var count := list.size()
					# 密集しているときは間引いて調べる
					var stride := 1 + count / 12
					var k := rng.randi() % stride if stride > 1 else 0
					while k < count:
						var o: Unit = list[k]
						if not o.dead:
							var d := p.distance_squared_to(o.pos)
							if d < best_d:
								best_d = d
								best = o
						k += stride
				x += 1 if edge else maxi(1, 2 * r)
	return best


## 自分以外の国の、いちばん近い兵や農民
func nearest_enemy(p: Vector2, mine: int, radius: float) -> Unit:
	var best: Unit = null
	for t in teams:
		if t == mine:
			continue
		var found := nearest_unit(p, t, radius)
		if found != null:
			best = found
			radius = p.distance_to(found.pos)
	return best


func nearest_enemy_building(p: Vector2, mine: int, radius: float, type := -1) -> Building:
	var best: Building = null
	for b in buildings:
		if b.dead or b.team == mine or (type >= 0 and b.type != type):
			continue
		var d := b.dist(p)
		if d < radius:
			radius = d
			best = b
	return best


func nearest_building(p: Vector2, team: int, radius: float, type := -1) -> Building:
	var best: Building = null
	var best_d := radius
	for b in buildings:
		if b.dead or b.team != team or (type >= 0 and b.type != type):
			continue
		var d := b.dist(p)
		if d < best_d:
			best_d = d
			best = b
	return best


func _unit_step(u: Unit) -> void:
	u.moving = false
	u.cool -= DT
	u.flash -= DT
	if u.type == Defs.PEASANT:
		_peasant_step(u)
	else:
		_soldier_step(u)
	# 近くの味方と重ならないように少し離れる(負荷を抑えるため交互に)
	if (u.id + int(time / DT)) % 3 == 0:
		var list: Array = _cells[u.team][_cell(u.pos)]
		var push := Vector2.ZERO
		var rad := 26.0 if u.type == Defs.CANNON else (18.0 if Defs.mounted(u.type) else 13.0)
		for k in mini(list.size(), 10):
			var o: Unit = list[(k + u.id) % list.size()]
			if o == u:
				continue
			var d := u.pos - o.pos
			var l := d.length_squared()
			if l < rad * rad:
				if l < 0.01:
					d = Vector2(rng.randf() - 0.5, rng.randf() - 0.5)
				push += d.normalized() * (rad - sqrt(l)) * 0.25
		if push != Vector2.ZERO and world.passable(u.pos + push):
			u.pos += push


func _move_to(u: Unit, goal: Vector2, anchor: Vector2) -> bool:
	var d2 := u.pos.distance_squared_to(goal)
	if d2 < 9.0:
		return true
	u.wp_t -= DT
	if u.wp_t <= 0.0 or u.pos.distance_squared_to(u.wp) < 64.0:
		u.wp_t = 0.3 + rng.randf() * 0.2
		# 近くなら自分の位置へ直接、遠ければ部隊共通の経路を使う
		if d2 < 200.0 * 200.0 and world.clear_line(u.pos, goal):
			u.wp = goal
		elif u.pos.distance_squared_to(anchor) > 200.0 * 200.0:
			u.wp = world.waypoint(u.pos, anchor)
		else:
			u.wp = world.waypoint(u.pos, goal)
	var to := u.wp - u.pos
	var len := to.length()
	if len < 0.5:
		u.wp_t = 0.0
		return false
	var step_len := minf(u.speed * DT, len)
	var next := u.pos + to / len * step_len
	if world.passable(next):
		u.pos = next
	elif world.passable(Vector2(next.x, u.pos.y)):
		u.pos.x = next.x
		u.wp_t = minf(u.wp_t, 0.1)
	elif world.passable(Vector2(u.pos.x, next.y)):
		u.pos.y = next.y
		u.wp_t = minf(u.wp_t, 0.1)
	elif not world.passable(u.pos):
		u.pos = world.nearest_open(u.pos)
	else:
		u.wp_t = 0.0
	u.moving = true
	if absf(to.x) > 2.0:
		u.face = signf(to.x)
	return false


func _soldier_step(u: Unit) -> void:
	var d: Dictionary = Defs.UNITS[u.type]
	var at_war := time >= peace
	if u.target != null and (u.target.dead or u.target.hidden or u.target.team == u.team):
		u.target = null
	if u.tbuild != null and (u.tbuild.dead or u.tbuild.team == u.team):
		u.tbuild = null
	if u.order == ATTACK and u.target == null and u.tbuild == null:
		u.order = IDLE
		u.goal = u.pos

	var shooter: bool = d["range"] > 0.0 and not unpaid[u.team] and not no_powder[u.team]
	var reach: float = d["range"] if shooter else 20.0

	# 敵を探す
	u.think -= DT
	if u.think <= 0.0 and at_war and u.order != MOVE:
		u.think = 0.4 + rng.randf() * 0.3
		if u.order != ATTACK:
			var scan: float = reach if u.order == HOLD else maxf(reach, 210.0)
			var found := nearest_enemy(u.pos, u.team, scan)
			if found != null:
				u.target = found
			elif u.target != null and u.pos.distance_to(u.target.pos) > scan:
				u.target = null
			if found == null and u.order != HOLD:
				u.tbuild = nearest_enemy_building(u.pos, u.team, maxf(reach, 120.0 if u.order == IDLE else 210.0))
			else:
				u.tbuild = null
				if found != null and not shooter and u.order != HOLD and not world.clear_line(u.pos, found.pos):
					var wall := nearest_enemy_building(u.pos, u.team, 60.0, Defs.WALL)
					if wall != null:
						u.target = null
						u.tbuild = wall

	if u.order != MOVE and at_war:
		if u.target != null:
			var dist := u.pos.distance_to(u.target.pos)
			if dist <= 22.0 and d["melee"] > 0.0:
				if u.cool <= 0.0:
					_melee(u, u.target)
				return
			if shooter and dist <= reach:
				if u.cool <= 0.0:
					_shoot(u, u.target.pos, u.target, null)
				return
			if u.order != HOLD:
				_move_to(u, u.target.pos, u.target.pos)
				return
		elif u.tbuild != null:
			var b := u.tbuild
			var dist := b.dist(u.pos)
			if shooter and dist <= reach:
				if u.cool <= 0.0:
					_shoot(u, b.center(), null, b)
				return
			if dist <= 26.0 and u.type != Defs.CANNON:
				if u.cool <= 0.0:
					u.cool = d["reload"]
					u.flash = 0.2
					# 建物は刃物では壊れにくい
					damage_building(b, (d["melee"] + upgrades[u.team][0] * 2.0) * 0.35, u.team)
				return
			if u.order != HOLD:
				var edge := u.pos.clamp(Vector2(b.x, b.y) * World.TS - Vector2(14, 14), Vector2(b.x + b.w, b.y + b.h) * World.TS + Vector2(14, 14))
				_move_to(u, edge, edge)
				return

	if u.order == MOVE or u.order == AMOVE:
		if _move_to(u, u.goal, u.anchor):
			u.order = IDLE
			u.face = 1.0 if u.team % 2 == 0 else -1.0
	elif u.order == IDLE and u.pos.distance_squared_to(u.goal) > 30.0 * 30.0:
		_move_to(u, u.goal, u.goal)


func _melee(u: Unit, t: Unit) -> void:
	var d: Dictionary = Defs.UNITS[u.type]
	u.cool = d["reload"] if d["range"] == 0.0 else 1.2
	u.flash = 0.2
	u.face = 1.0 if t.pos.x >= u.pos.x else -1.0
	var dmg: float = d["melee"] + upgrades[u.team][0] * 2.0
	# 兵種の相性
	if u.type == Defs.PIKE and Defs.mounted(t.type):
		dmg *= 2.5
	elif u.type == Defs.CAVALRY and (t.type == Defs.MUSKET or t.type == Defs.CANNON):
		dmg *= 1.8
	damage(t, dmg, u.team, true)
	if rng.randf() < 0.02:
		events.append(["clash", u.pos])


func _shoot(u: Unit, at: Vector2, t: Unit, b: Building) -> void:
	var d: Dictionary = Defs.UNITS[u.type]
	u.cool = d["reload"] * rng.randf_range(0.9, 1.15)
	u.flash = 0.25
	u.face = 1.0 if at.x >= u.pos.x else -1.0
	var dmg: float = d["shot"] + upgrades[u.team][2] * 4.0
	if u.type == Defs.GRENADIER:
		if raining():
			u.cool *= 1.4
		_drain[u.team][Defs.IRON] += 0.2
		_drain[u.team][Defs.COAL] += 0.4
		balls.append({"from": u.pos, "to": at, "t": 0.0, "dur": u.pos.distance_to(at) / 300.0 + 0.2, "dmg": dmg, "team": u.team, "small": true})
		events.append(["musket", u.pos, at - u.pos])
		return
	if u.type == Defs.CANNON:
		if raining():
			u.cool *= 1.4
		_drain[u.team][Defs.IRON] += 3.0
		_drain[u.team][Defs.COAL] += 4.0
		var dur := u.pos.distance_to(at) / 520.0 + 0.1
		balls.append({"from": u.pos, "to": at, "t": 0.0, "dur": dur, "dmg": dmg, "team": u.team})
		events.append(["cannon", u.pos, at - u.pos])
	else:
		_drain[u.team][Defs.IRON] += 0.08
		_drain[u.team][Defs.COAL] += 0.12
		events.append(["musket", u.pos, at - u.pos])
		var chance: float = 0.85 - 0.5 * u.pos.distance_to(at) / d["range"]
		if u.formed:
			chance += 0.12
		if raining():
			chance *= 0.5
		if rng.randf() < chance:
			if t != null:
				damage(t, dmg, u.team, false)
			elif b != null:
				damage_building(b, dmg * 0.15, u.team)


func damage(t: Unit, dmg: float, by_team: int, melee: bool) -> void:
	if t.dead:
		return
	if melee:
		var armor: float = Defs.UNITS[t.type]["def"] + upgrades[t.team][1]
		if t.formed:
			armor += 2.0
		dmg = maxf(1.0, dmg - armor)
	else:
		dmg = maxf(2.0, dmg - upgrades[t.team][1] * 1.5)
	t.hp -= dmg
	if t.hp <= 0.0:
		t.dead = true
		lost[t.team] += 1
		pop[t.team] -= 1
		kills[by_team] += 1
		events.append(["die", t.pos, t.team, t.type])


func damage_building(b: Building, dmg: float, _by_team: int) -> void:
	if b.dead:
		return
	b.hp -= dmg
	if b.hp <= 0.0:
		b.dead = true
		while not b.miners.is_empty():
			leave_mine(b, 1)
		for dy in b.h:
			for dx in b.w:
				world.occupied[world.idx(b.x + dx, b.y + dy)] = 0
		world.version += 1
		events.append(["ruin", b.center(), b.w])


func _balls_step() -> void:
	var i := balls.size() - 1
	while i >= 0:
		var ball: Dictionary = balls[i]
		ball["t"] += DT
		if ball["t"] >= ball["dur"]:
			var at: Vector2 = ball["to"]
			var team: int = ball["team"]
			var c := _cell(at)
			if ball.has("small"):
				_grenade(at, ball["dmg"], team)
				balls.remove_at(i)
				i -= 1
				continue
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var k := c + dy * GRID + dx
					if k < 0 or k >= GRID * GRID:
						continue
					for t in Defs.MAX_TEAMS:  # 砲弾は敵味方を区別しない
						for o: Unit in _cells[t][k]:
							var d := at.distance_to(o.pos)
							if d < 48.0:
								damage(o, ball["dmg"] * (1.0 - d / 80.0), team, false)
			for b in buildings:
				if not b.dead and b.team != team and b.dist(at) < 24.0:
					damage_building(b, ball["dmg"] * 2.0, team)
			events.append(["boom", at])
			balls.remove_at(i)
		i -= 1


## 擲弾は狭い範囲の敵だけを傷つけ、建物と城壁によく効く
func _grenade(at: Vector2, dmg: float, team: int) -> void:
	var c := _cell(at)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var k := c + dy * GRID + dx
			if k >= 0 and k < GRID * GRID:
				for t in Defs.MAX_TEAMS:
					if t == team:
						continue
					for o: Unit in _cells[t][k]:
						if at.distance_to(o.pos) < 34.0:
							damage(o, dmg * (1.0 - at.distance_to(o.pos) / 60.0), team, false)
	for b in buildings:
		if not b.dead and b.team != team and b.dist(at) < 20.0:
			damage_building(b, dmg * 5.0, team)
	events.append(["boom", at])


func _dropoff(u: Unit) -> Building:
	var best: Building = null
	var best_d := 1e18
	for b in buildings:
		if b.dead or not b.done or b.team != u.team:
			continue
		var ok := b.type == Defs.TOWN
		if u.carry_res == Defs.FOOD:
			ok = ok or b.type == Defs.MILL
		else:
			ok = ok or b.type == Defs.DEPOT
		if ok:
			var d := b.dist(u.pos)
			if d < best_d:
				best_d = d
				best = b
	return best


func _peasant_step(u: Unit) -> void:
	match u.order:
		MOVE, AMOVE:
			if _move_to(u, u.goal, u.anchor):
				u.order = IDLE
		ATTACK:
			if u.target != null and not u.target.dead and u.target.team != u.team:
				if u.pos.distance_to(u.target.pos) <= 20.0:
					if u.cool <= 0.0:
						_melee(u, u.target)
				else:
					_move_to(u, u.target.pos, u.target.pos)
			else:
				u.order = IDLE
				u.goal = u.pos
		GATHER:
			if u.res_tile < 0 or world.tiles[u.res_tile] != u.res_kind:
				u.res_tile = world.find_resource(u.pos, u.res_kind, 10)
				if u.res_tile < 0:
					u.order = IDLE
					u.goal = u.pos
					return
			var p := world.center(u.res_tile % World.N, u.res_tile / World.N)
			var reach := 14.0 if u.res_kind == World.FIELD else World.TS * 0.95
			if u.pos.distance_to(p) > reach:
				_move_to(u, p, p)
				return
			var res := Defs.FOOD if u.res_kind == World.FIELD else (Defs.WOOD if u.res_kind == World.TREE else (Defs.GOLD if u.res_kind == World.ORE else Defs.STONE))
			if res != u.carry_res:
				u.carry = 0
				u.carry_res = res
			u.work += DT
			u.face = 1.0 if p.x >= u.pos.x else -1.0
			u.flash = 0.2 if fmod(u.work, 0.5) < 0.2 else 0.0
			if u.work >= 0.5:
				u.work = 0.0
				if u.res_kind == World.FIELD:
					u.carry += 1
				else:
					u.carry += world.take(u.res_tile, 1)
				if u.carry >= 10:
					u.order = RETURN
		RETURN:
			var b := _dropoff(u)
			if b == null:
				u.order = IDLE
				return
			if b.dist(u.pos) <= 20.0:
				stock[u.team][u.carry_res] += u.carry
				u.carry = 0
				u.order = GATHER if u.res_kind >= 0 else IDLE
				u.goal = u.pos
			else:
				var edge := u.pos.clamp(Vector2(b.x, b.y) * World.TS - Vector2(12, 12), Vector2(b.x + b.w, b.y + b.h) * World.TS + Vector2(12, 12))
				_move_to(u, edge, edge)
		BUILD:
			var b := u.tbuild
			if b == null or b.dead or b.team != u.team:
				u.order = IDLE
				u.goal = u.pos
				return
			var full: float = Defs.BUILDINGS[b.type]["hp"]
			if b.done and b.hp >= full:
				_after_build(u, b)
				return
			if b.dist(u.pos) > 22.0:
				var edge := u.pos.clamp(Vector2(b.x, b.y) * World.TS - Vector2(14, 14), Vector2(b.x + b.w, b.y + b.h) * World.TS + Vector2(14, 14))
				_move_to(u, edge, edge)
				return
			u.work += DT
			u.flash = 0.2 if fmod(u.work, 0.5) < 0.2 else 0.0
			var total: float = Defs.BUILDINGS[b.type]["work"]
			# 大勢で建てるほど速い(1人増えるごとの効果は控えめ)
			var rate := DT * 0.55
			if not b.done:
				b.progress += rate
				b.hp = minf(full, b.hp + full * 0.9 * rate / total)
				if b.progress >= total:
					_on_built(b)
			else:
				b.hp = minf(full, b.hp + full * rate / total)
		MINING:
			var b := u.tbuild
			if b == null or b.dead or b.team != u.team or b.miners.size() >= 15:
				u.order = IDLE
				u.goal = u.pos
				return
			if b.dist(u.pos) <= 20.0:
				b.miners.append(u)
				u.hidden = true
			else:
				var edge := u.pos.clamp(Vector2(b.x, b.y) * World.TS - Vector2(12, 12), Vector2(b.x + b.w, b.y + b.h) * World.TS + Vector2(12, 12))
				_move_to(u, edge, edge)


func _after_build(u: Unit, b: Building) -> void:
	u.order = IDLE
	u.goal = u.pos
	u.tbuild = null
	if b.type == Defs.MINE:
		if b.miners.size() < 15:
			order_work([u], b)
	elif b.type == Defs.MILL:
		order_work([u], b)
	elif b.type == Defs.DEPOT:
		var t := world.find_resource(b.center(), World.TREE, 14)
		if t >= 0:
			order_gather([u], t)
	else:
		# 近くに未完成の建物があれば続けて手伝う
		var next: Building = null
		var near := 400.0
		for o in buildings:
			if not o.dead and not o.done and o.team == u.team and o.dist(u.pos) < near:
				near = o.dist(u.pos)
				next = o
		if next != null:
			order_work([u], next)


func _building_step(b: Building) -> void:
	if not b.done:
		return
	if b.type == Defs.TOWER:
		b.cool -= DT
		if b.cool <= 0.0:
			b.cool = 0.5
			if time >= peace:
				var t := nearest_enemy(b.center(), b.team, 340.0)
				if t != null:
					b.cool = 2.5
					events.append(["cannon", b.center() + Vector2(0, -40), t.pos - b.center()])
					balls.append({"from": b.center() + Vector2(0, -40), "to": t.pos, "t": 0.0,
						"dur": b.center().distance_to(t.pos) / 520.0, "dmg": 55.0, "team": b.team})
	if b.endless >= 0 and b.queue.is_empty() and pop[b.team] < pop_cap[b.team]:
		enqueue(b, b.endless, 1)
	if b.queue.is_empty() or pop[b.team] >= pop_cap[b.team]:
		return
	b.train_t += DT
	var type := b.queue[0]
	if b.train_t >= Defs.UNITS[type]["time"]:
		b.train_t = 0.0
		b.queue.pop_front()
		var door := world.nearest_open(b.center() + Vector2(rng.randf_range(-30, 30), (b.h * 0.5 + 0.4) * World.TS))
		var u := add_unit(b.team, type, door)
		var spread := Vector2(rng.randf_range(-50, 50), rng.randf_range(-30, 50))
		u.goal = world.nearest_open(b.rally + spread)
		u.anchor = u.goal
		u.order = MOVE


func _every_second() -> void:
	# 死んだ者を取り除く
	var alive: Array[Unit] = []
	for u in units:
		if not u.dead:
			alive.append(u)
	units = alive
	var standing: Array[Building] = []
	for b in buildings:
		if not b.dead:
			standing.append(b)
	buildings = standing
	_recount()
	var soldiers := [0, 0, 0, 0]
	for u in units:
		if u.type != Defs.PEASANT:
			soldiers[u.team] += 1
	for t in teams:
		peak[t] = maxi(peak[t], soldiers[t])

	for b in buildings:
		if b.type == Defs.MINE and b.done:
			stock[b.team][b.res] += b.miners.size()

	if economy:
		for t in teams:
			var eat := 0.0
			var pay_gold := 0.0
			for u in units:
				if u.team == t:
					eat += Defs.UNITS[u.type]["eat"]
					pay_gold += Defs.UNITS[u.type]["pay"]
			_drain[t][Defs.FOOD] += eat
			_drain[t][Defs.GOLD] += pay_gold
			for r in 6:
				var n := int(_drain[t][r])
				_drain[t][r] -= n
				stock[t][r] = maxi(0, stock[t][r] - n)
			starving[t] = stock[t][Defs.FOOD] <= 0
			unpaid[t] = stock[t][Defs.GOLD] <= 0
			no_powder[t] = stock[t][Defs.IRON] <= 0 or stock[t][Defs.COAL] <= 0
		for u in units:
			if starving[u.team] and u.type != Defs.PEASANT and Defs.UNITS[u.type]["eat"] > 0.0:
				damage(u, 4.0, (u.team + 1) % teams, false)
		_check_winner()
	else:
		var left := [0, 0, 0, 0]
		for u in units:
			if u.type != Defs.CANNON and u.type != Defs.DRUMMER:
				left[u.team] += 1
		for t in teams:
			if left[t] < 20:
				out[t] = true
		_settle()
	_capture()


## 護衛のいない農民と大砲は敵に奪われる
func _capture() -> void:
	if time < peace:
		return
	_rebuild_grid()
	for u in units:
		if u.dead or u.hidden or (u.type != Defs.PEASANT and u.type != Defs.CANNON):
			continue
		var e := nearest_enemy(u.pos, u.team, 40.0)
		if e == null or e.type == Defs.PEASANT or e.type == Defs.CANNON:
			continue
		var guarded := false
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var k := _cell(u.pos) + dy * GRID + dx
				if k >= 0 and k < GRID * GRID:
					for o: Unit in _cells[u.team][k]:
						if o.type != Defs.PEASANT and o.type != Defs.CANNON and u.pos.distance_to(o.pos) < 110.0:
							guarded = true
		if not guarded:
			pop[u.team] -= 1
			u.team = e.team
			pop[u.team] += 1
			order_stop([u], false)
			events.append(["capture", u.pos, u.team])


func _recount() -> void:
	pop = [0, 0, 0, 0]
	pop_cap = [0, 0, 0, 0]
	for u in units:
		if not u.dead:
			pop[u.team] += 1
	for b in buildings:
		if b.done and not b.dead:
			pop_cap[b.team] = mini(Defs.POP_MAX, pop_cap[b.team] + Defs.BUILDINGS[b.type]["pop"])


func _check_winner() -> void:
	if winner >= 0:
		return
	if defense:
		if not buildings.any(func(b: Building) -> bool: return b.team == 0 and b.type == Defs.TOWN):
			winner = 1
		return
	for t in teams:
		if out[t]:
			continue
		var core := false
		for b in buildings:
			if not b.dead and b.team == t and (b.type == Defs.TOWN or (b.done and (b.type == Defs.BARRACKS or b.type == Defs.STABLE or b.type == Defs.FOUNDRY))):
				core = true
				break
		if not core:
			out[t] = true
			events.append(["out", t])
			if teams > 2:
				_wipe(t)
	_settle()


## 残りが1か国になったら勝者を決める
func _settle() -> void:
	if winner >= 0:
		return
	var alive: Array = range(teams).filter(func(t: int) -> bool: return not out[t])
	if alive.size() <= 1:
		winner = alive[0] if alive.size() == 1 else teams - 1


## 滅んだ国の兵と建物を戦場から消す(3か国以上のとき)
func _wipe(team: int) -> void:
	for b in buildings:
		if b.team == team:
			damage_building(b, 1e9, team)
	for u in units:
		if u.team == team and not u.dead:
			u.dead = true
			pop[team] -= 1
			events.append(["die", u.pos, u.team, u.type])


# ───────────── 保存と読み込み ─────────────

const _U := ["id", "team", "type", "pos", "hp", "order", "goal", "anchor", "speed", "cool", "res_kind", "res_tile",
	"carry", "carry_res", "work", "hidden", "face", "formed", "think", "wp", "wp_t", "flash", "moving"]
const _B := ["id", "team", "type", "x", "y", "w", "h", "hp", "progress", "done", "queue", "train_t", "endless",
	"rally", "res", "cool"]
const _S := ["stock", "upgrades", "pop", "pop_cap", "starving", "unpaid", "no_powder", "kills", "peak", "time",
	"peace", "balls", "next_id", "economy", "defense", "winner", "paused", "teams", "out", "lost"]
const _W := ["tiles", "amount", "occupied", "deposit_res", "starts"]


func to_data() -> Dictionary:
	var data := {"units": [], "buildings": [], "world": {}, "rng": rng.state, "drain": _drain.duplicate(true), "second": _second}
	for k: String in _S:
		data[k] = get(k)
	for k: String in _W:
		data["world"][k] = world.get(k)
	for u in units:
		if u.dead:
			continue
		var d := {}
		for k: String in _U:
			d[k] = u.get(k)
		d["target"] = u.target.id if u.target != null and not u.target.dead else 0
		d["tbuild"] = u.tbuild.id if u.tbuild != null and not u.tbuild.dead else 0
		data["units"].append(d)
	for b in buildings:
		if b.dead:
			continue
		var d := {}
		for k: String in _B:
			d[k] = b.get(k)
		d["miners"] = b.miners.filter(func(u: Unit) -> bool: return not u.dead).map(func(u: Unit) -> int: return u.id)
		data["buildings"].append(d)
	return data


func from_data(data: Dictionary) -> void:
	for k: String in _S:
		if data.has(k):  # 前の版の保存には無いものがある
			set(k, data[k])
	for k: String in _W:
		if k == "starts":
			world.starts.assign(data["world"][k])
		else:
			world.set(k, data["world"][k])
	world.version += 1
	world.reset_cache()
	world.removed_trees.clear()
	rng.state = data["rng"]
	_drain = data["drain"]
	_second = data["second"]
	var by_unit := {}
	var by_building := {}
	units.clear()
	buildings.clear()
	balls = data["balls"].duplicate(true)
	for d: Dictionary in data["buildings"]:
		var b := Building.new()
		for k: String in _B:
			if k == "queue":
				b.queue.assign(d[k])
			else:
				b.set(k, d[k])
		buildings.append(b)
		by_building[b.id] = b
	for d: Dictionary in data["units"]:
		var u := Unit.new()
		for k: String in _U:
			u.set(k, d[k])
		u.prev = u.pos
		units.append(u)
		by_unit[u.id] = u
	for i in units.size():
		var d: Dictionary = data["units"][i]
		units[i].target = by_unit.get(d["target"])
		units[i].tbuild = by_building.get(d["tbuild"])
	for i in buildings.size():
		for id: int in data["buildings"][i]["miners"]:
			if by_unit.has(id):
				buildings[i].miners.append(by_unit[id])
	_rebuild_grid()
