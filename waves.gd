extends RefCounted
## 防衛戦: 敵の波が次々に町の中心を襲う。全部しのげば勝ち。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")

const TOTAL := 10
const FIRST := 180.0
const INTERVAL := 100.0

var sim: Sim
var level := 1
var wave := 0
var next_time := FIRST
var _t := 0.0


func setup(s: Sim, difficulty: int) -> void:
	sim = s
	level = difficulty
	sim.defense = true


func update(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	_t = 2.0
	# 攻め手は食料や弾薬に困らない
	for r in 6:
		sim.stock[1][r] = 99999
	var target := Vector2.INF
	for b in sim.buildings:
		if b.team == 0 and b.type == Defs.TOWN:
			target = sim.world.nearest_open(b.center() + Vector2(0, 130))
	if target == Vector2.INF:
		return
	var waiting: Array = []
	var alive := 0
	for u in sim.units:
		if u.team == 1 and not u.dead:
			alive += 1
			if u.order == Sim.IDLE and u.target == null and u.tbuild == null:
				waiting.append(u)
	if not waiting.is_empty():
		sim.order_move(waiting, target, Vector2.ZERO, true)
	if wave < TOTAL and sim.time >= next_time:
		_spawn(target)
		next_time = sim.time + INTERVAL
	elif wave >= TOTAL and alive == 0 and sim.winner < 0:
		sim.winner = 0


func size_of(n: int) -> int:
	return int((20 + n * n * 3 + n * 8) * [0.6, 1.0, 1.5][level])


func _spawn(target: Vector2) -> void:
	wave += 1
	var s := sim.world.starts[1]
	var home := sim.world.center(s.x, s.y)
	var list: Array = []
	for i in size_of(wave):
		var type := Defs.PIKE if i % 2 == 0 else Defs.MUSKET
		if wave >= 4 and i % 9 == 0:
			type = Defs.CAVALRY
		elif wave >= 6 and i % 11 == 0:
			type = Defs.DRAGOON
		elif wave >= 5 and i % 13 == 0:
			type = Defs.GRENADIER
		var p := home + Vector2((i % 20 - 10) * 22.0, (i / 20 - 4) * 22.0)
		list.append(sim.add_unit(1, type, sim.world.nearest_open(p)))
	if wave >= 5:
		for i in (wave - 3) / 2:
			list.append(sim.add_unit(1, Defs.CANNON, sim.world.nearest_open(home + Vector2(i * 60.0 - 90.0, 0))))
	sim.order_move(list, target, Vector2.ZERO, true)
	sim.events.append(["warn", "第%d波が来る！ (%d人)" % [wave, list.size()]])
