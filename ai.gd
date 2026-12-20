extends RefCounted
## コンピューターの指揮官。プレイヤーと同じ命令と代金で動く。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")

var sim: Sim
var team := 1
var level := 1          # 0=やさしい 1=ふつう 2=つよい
var _t := 0.0
var _wave := 0
var _next_attack := 0.0
var _attackers: Array = []
var battle := false     # 大会戦: 経済はなく、突撃するだけ
var _target_team := 0


func setup(s: Sim, t: int, difficulty: int) -> void:
	sim = s
	team = t
	level = difficulty
	_next_attack = s.peace + [420.0, 300.0, 180.0][level]


## 保存や、対戦の食い違い直しに使う状態
func save() -> Dictionary:
	return {"team": team, "level": level, "battle": battle, "t": _t, "wave": _wave, "next": _next_attack,
		"attackers": _attackers.filter(func(u: Sim.Unit) -> bool: return not u.dead).map(func(u: Sim.Unit) -> int: return u.id)}


func load(d: Dictionary) -> void:
	_t = d.get("t", 0.0)
	_wave = d["wave"]
	_next_attack = d["next"]
	var ids := {}
	for id: int in d["attackers"]:
		ids[id] = true
	_attackers = sim.units.filter(func(u: Sim.Unit) -> bool: return ids.has(u.id))


## 大会戦: 手の空いた兵を、いちばん近い敵の集まりへ向かわせる
func _charge() -> void:
	var sums := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	var counts := [0, 0, 0, 0]
	var waiting: Array = []
	for u in sim.units:
		if u.dead:
			continue
		sums[u.team] += u.pos
		counts[u.team] += 1
		if u.team == team and u.order == Sim.IDLE and u.target == null and u.type != Defs.CANNON:
			waiting.append(u)
	if waiting.size() <= 10:
		return
	var from: Vector2 = sums[team] / counts[team]
	var best := Vector2.INF
	for t in sim.teams:
		if t != team and counts[t] > 0:
			var mid: Vector2 = sums[t] / counts[t]
			if from.distance_squared_to(mid) < from.distance_squared_to(best):
				best = mid
	if best != Vector2.INF:
		sim.order_move(waiting, best, Vector2.ZERO, true, 0)


func update(delta: float) -> void:
	_t -= delta
	if _t > 0.0 or sim.out[team]:
		return
	if battle:
		_t = 5.0
		_charge()
		return
	_t = 1.5
	# 難易度による資源の手当て
	var bonus: int = [0, 2, 6][level]
	for r in 6:
		sim.stock[team][r] += bonus

	var count := {}
	var building_now := 0
	for b in sim.buildings:
		if b.team == team and not b.dead:
			count[b.type] = count.get(b.type, 0) + 1
			if not b.done:
				building_now += 1
	var peasants: Array = []
	var idle: Array = []
	var army: Array = []
	var officers := 0
	var drummers := 0
	for u in sim.units:
		if u.team != team or u.dead:
			continue
		if u.type == Defs.PEASANT:
			peasants.append(u)
			if u.order == Sim.IDLE and not u.hidden:
				idle.append(u)
		else:
			army.append(u)
			if u.type == Defs.OFFICER:
				officers += 1
			elif u.type == Defs.DRUMMER:
				drummers += 1

	_economy(count, peasants, idle, building_now)
	_military(count, army, officers, drummers)
	_tactics(army)


func _economy(count: Dictionary, peasants: Array, idle: Array, building_now: int) -> void:
	var town: Sim.Building = null
	for b in sim.buildings:
		if b.team == team and b.type == Defs.TOWN and b.done:
			town = b
	var max_peasants: int = [60, 90, 130][level]
	if town != null and town.queue.size() < 3 and peasants.size() < max_peasants and sim.pop[team] < sim.pop_cap[team]:
		sim.enqueue(town, Defs.PEASANT, 2)

	if building_now < 3:
		var want := -1
		if sim.pop_cap[team] - sim.pop[team] < 25 and sim.pop_cap[team] < Defs.POP_MAX:
			want = Defs.HOUSE
		elif count.get(Defs.MILL, 0) < 1:
			want = Defs.MILL
		elif count.get(Defs.MINE, 0) < 3 and peasants.size() > 24:
			want = Defs.MINE
		elif count.get(Defs.BARRACKS, 0) < 1 and peasants.size() > 26:
			want = Defs.BARRACKS
		elif count.get(Defs.DEPOT, 0) < 1:
			want = Defs.DEPOT
		elif count.get(Defs.SMITHY, 0) < 1 and sim.time > 420.0:
			want = Defs.SMITHY
		elif count.get(Defs.BARRACKS, 0) < 1 + level and sim.stock[team][Defs.WOOD] > 700:
			want = Defs.BARRACKS
		elif count.get(Defs.STABLE, 0) < 1 and sim.time > 480.0:
			want = Defs.STABLE
		elif count.get(Defs.FOUNDRY, 0) < 1 and sim.time > 660.0 and level > 0:
			want = Defs.FOUNDRY
		elif count.get(Defs.MILL, 0) < 2 and peasants.size() > 60:
			want = Defs.MILL
		if want >= 0:
			var b := _build(want)
			if b != null:
				var helpers: Array = idle.slice(0, 6)
				if helpers.size() < 5:
					for u: Sim.Unit in peasants:
						if not u.hidden and (u.order == Sim.GATHER or u.order == Sim.RETURN):
							helpers.append(u)
							if helpers.size() >= 5:
								break
				sim.order_work(helpers, b)
				for u: Sim.Unit in helpers:
					idle.erase(u)

	# 鉱山を埋め、残りは不足している資源へ
	for b in sim.buildings:
		if b.team == team and b.type == Defs.MINE and b.done:
			var need := 12 - b.miners.size()
			for u: Sim.Unit in peasants:
				if need <= 0:
					break
				if u.order == Sim.MINING and u.tbuild == b:
					need -= 1
			while need > 0 and not idle.is_empty():
				sim.order_work([idle.pop_back()], b)
				need -= 1
			if need > 0:
				for u: Sim.Unit in peasants:
					if need <= 0 or peasants.size() < 30:
						break
					if not u.hidden and u.order == Sim.GATHER:
						sim.order_work([u], b)
						need -= 1
	var home := sim.world.center(sim.world.starts[team].x, sim.world.starts[team].y)
	var workers := [0, 0, 0, 0]
	for u: Sim.Unit in peasants:
		if u.order == Sim.GATHER or u.order == Sim.RETURN:
			var k := 0 if u.res_kind == World.FIELD else (1 if u.res_kind == World.TREE else (3 if u.res_kind == World.ORE else 2))
			workers[k] += 1
	for u: Sim.Unit in idle:
		var weights := [0.45, 0.32, 0.13, 0.1]
		if count.get(Defs.MILL, 0) == 0:
			weights = [0.0, 0.6, 0.25, 0.15]
		var total: int = workers[0] + workers[1] + workers[2] + workers[3] + 1
		var pick := 0
		var lack := -1e9
		for k in 4:
			var l: float = weights[k] * total - workers[k]
			if l > lack:
				lack = l
				pick = k
		var t := sim.world.find_resource(home, [World.FIELD, World.TREE, World.STONE, World.ORE][pick], 60)
		if t < 0:
			t = sim.world.find_resource(home, World.TREE, 60)
		if t >= 0:
			sim.order_gather([u], t)
			workers[pick] += 1


func _build(type: int) -> Sim.Building:
	var w := sim.world
	var s := w.starts[team]
	var d: Dictionary = Defs.BUILDINGS[type]
	if type == Defs.MINE:
		var best := -1
		var best_d := 1e18
		var have := {}
		for b in sim.buildings:
			if b.team == team and b.type == Defs.MINE:
				have[b.res] = true
		for i: int in w.deposit_res:
			var x := i % World.N
			var y := i / World.N
			var dist := Vector2(x - s.x, y - s.y).length() + (100.0 if have.has(w.deposit_res[i]) else 0.0)
			if w.occupied[i] == 0 and dist < best_d:
				best_d = dist
				best = i
		if best < 0:
			return null
		return sim.place(team, type, best % World.N, best / World.N)
	# 兵舎は地図の中央寄りに建てる
	var dx := 1 if s.x < World.N / 2 else -1
	var dy := 1 if s.y < World.N / 2 else -1
	for r in range(4, 24):
		for attempt in 14:
			var a := sim.rng.randf() * TAU
			var x := s.x + int(cos(a) * r) - int(d["w"]) / 2
			var y := s.y + int(sin(a) * r) - int(d["h"]) / 2
			if type == Defs.BARRACKS:
				x = s.x + int(cos(a) * r) + 2 * dx
				y = s.y + int(sin(a) * r) + 4 * dy
			# 周りに1マスの通路を残す
			if w.can_place(x - 1, y - 1, d["w"] + 2, d["h"] + 2):
				return sim.place(team, type, x, y)
	return null


func _military(count: Dictionary, army: Array, officers: int, drummers: int) -> void:
	var cap: int = [250, 500, 900][level]
	if army.size() >= cap:
		return
	for b in sim.buildings:
		if b.team != team or not b.done or b.queue.size() >= 4:
			continue
		if b.type == Defs.BARRACKS:
			if officers < army.size() / 90 + 1 and army.size() > 20:
				sim.enqueue(b, Defs.OFFICER, 1)
			if drummers < officers:
				sim.enqueue(b, Defs.DRUMMER, 1)
			var roll := sim.rng.randf()
			sim.enqueue(b, Defs.MUSKET if roll < 0.45 else (Defs.PIKE if roll < 0.9 else Defs.GRENADIER), 4)
		elif b.type == Defs.STABLE:
			sim.enqueue(b, Defs.CAVALRY if sim.rng.randf() < 0.65 else Defs.DRAGOON, 2)
		elif b.type == Defs.FOUNDRY:
			var cannons := 0
			for u: Sim.Unit in army:
				if u.type == Defs.CANNON:
					cannons += 1
			if cannons < 2 + level * 3:
				sim.enqueue(b, Defs.CANNON, 1)
	if count.get(Defs.SMITHY, 0) > 0 and sim.stock[team][Defs.GOLD] > 600:
		sim.research(team, sim.rng.randi_range(0, 2))


func _tactics(army: Array) -> void:
	if sim.time < sim.peace:
		return
	var home := sim.world.center(sim.world.starts[team].x, sim.world.starts[team].y)
	var threat := sim.nearest_enemy(home, team, 800.0)
	if threat != null:
		var defenders: Array = []
		for u: Sim.Unit in army:
			if u.order == Sim.IDLE:
				defenders.append(u)
		sim.order_move(defenders, threat.pos, Vector2.ZERO, true, 0)

	var waiting: Array = []
	for u: Sim.Unit in army:
		if not _attackers.has(u):
			waiting.append(u)
	var need: int = [50, 80, 100][level] + _wave * [20, 40, 60][level]
	need = mini(need, [200, 400, 600][level])
	var target := _target()
	if target == Vector2.INF:
		return
	if sim.time >= _next_attack and waiting.size() >= need:
		_attackers.append_array(waiting)
		_wave += 1
		_next_attack = sim.time + [240.0, 180.0, 120.0][level]
		sim.order_move(waiting, target, Vector2.ZERO, true, 0)
		sim.events.append(["warn", "敵軍が進軍を開始した！", _target_team])
	var alive: Array = []
	for u: Sim.Unit in _attackers:
		if not u.dead and u.team == team:
			alive.append(u)
			if u.order == Sim.IDLE:
				sim.order_move([u], target + Vector2(sim.rng.randf_range(-150, 150), sim.rng.randf_range(-150, 150)), Vector2.ZERO, true)
	_attackers = alive


## 近い国を狙う。町の中心と兵舎は少し遠くても優先する
func _target() -> Vector2:
	var home := sim.world.center(sim.world.starts[team].x, sim.world.starts[team].y)
	var best := Vector2.INF
	var score := 1e18
	for b in sim.buildings:
		if b.team == team or b.dead:
			continue
		var s := home.distance_to(b.center()) - (1500.0 if b.type == Defs.TOWN else (700.0 if b.type == Defs.BARRACKS else 0.0))
		if s < score:
			score = s
			best = b.center()
			_target_team = b.team
	if best != Vector2.INF:
		best = sim.world.nearest_open(best + Vector2(0, 130))
	return best
