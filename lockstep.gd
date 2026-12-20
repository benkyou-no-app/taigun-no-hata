extends RefCounted
## 2〜4台で同じゲームを進める(ロックステップ方式)。
## 送るのは「命令」だけ。全員の命令がそろってから同じ順番で実行するので、何千人いても通信は軽い。
## 部屋を作った人が中心になり、参加者の命令をほかの参加者へ回す。

const Sim := preload("res://sim.gd")
const Net := preload("res://net.gd")

const TICKS := 2   # 1ターン = 0.1秒
const CHECK := 20  # 何ターンごとに食い違いを調べるか

var sim: Sim
var bots: Array = []  # コンピューターの国。どの端末でも同じように動かす
var net: Net
var my := 0          # 自分の国。0 は部屋を作った人
var players := 2
var delay := 3       # 命令が実行されるまでのターン数
var turn := 0
var tick := 0
var acc := 0.0
var waiting := 0.0   # 相手を待っている秒数
var resyncs := 0
var synced := false  # この更新で状態を入れ直した(画面側の作り直し用)
var newly_left: Array = []  # 抜けた国(画面に知らせる用)

var _gone := {}      # 抜けた国
var _pending: Array = []
var _inputs := {}    # ターン -> 国ごとの命令
var _checks := {}
var _sent := 2
var _need_sync := false
var _sync_turn := -1


func setup(s: Sim, n: Net, team: int, count := 2) -> void:
	sim = s
	net = n
	my = team
	players = count
	delay = 3 if count == 2 else 4  # 3人以上は中継する分だけ余裕を持つ
	_sent = delay - 1
	for t in delay:
		var row: Array = []
		for p in players:
			row.append([])
		_inputs[t] = row


func issue(cmd: Array) -> void:
	_pending.append(cmd)


func alpha() -> float:
	return clampf(acc / Sim.DT, 0.0, 1.0)


func update(delta: float) -> void:
	net.poll(delta)
	while not net.gone.is_empty():
		var team: int = net.gone.pop_front()
		_gone[team] = true
		newly_left.append(team)
		net.send(["g", team])
	while not net.inbox.is_empty():
		var e: Array = net.inbox.pop_front()
		_receive(e[0], e[1])
	if net.state != "connected":
		return
	if my == 0:
		_fill_gone()
	acc = minf(acc + delta, 0.3)
	var n := 0
	while acc >= Sim.DT and n < 6:
		if tick == 0 and not _begin_turn():
			waiting += delta
			acc = Sim.DT
			return
		waiting = 0.0
		if not sim.paused:
			sim.step()
			for bot: RefCounted in bots:
				bot.update(Sim.DT)
		acc -= Sim.DT
		n += 1
		tick += 1
		if tick >= TICKS:
			tick = 0
			turn += 1


func _row(t: int) -> Array:
	if not _inputs.has(t):
		var row: Array = []
		row.resize(players)
		_inputs[t] = row
	return _inputs[t]


## 抜けた人の分は、部屋を作った人が「何もしない」を代わりに配る
func _fill_gone() -> void:
	for team: int in _gone:
		for t in range(turn, turn + delay + 1):
			var row := _row(t)
			if row[team] == null:
				row[team] = []
				net.send(["i", t, team, []])


func _begin_turn() -> bool:
	while _sent < turn + delay:
		_sent += 1
		var mine := _pending.duplicate()
		_row(_sent)[my] = mine
		net.send(["i", _sent, my, mine])
		_pending.clear()
	var row := _row(turn)
	for cmds: Variant in row:
		if cmds == null:
			return false
	if _need_sync and my == 0:
		_need_sync = false
		_sync_turn = turn
		var data := var_to_bytes(sim.to_data())
		var states := bots.map(func(bot: RefCounted) -> Dictionary: return bot.save())
		sim.from_data(bytes_to_var(data))
		_load_bots(states)
		net.send(["s", turn, data.compress(FileAccess.COMPRESSION_ZSTD), data.size(), states])
		_checks.clear()
		resyncs += 1
		synced = true
	if turn % CHECK == 0:
		var sum := sim.checksum()
		if my == 0:
			_check(turn, 0, sum)
		else:
			net.send(["c", turn, sum])
	for team in players:
		for cmd: Variant in row[team]:
			if cmd is Array and not cmd.is_empty():
				sim.apply(team, cmd)
	_inputs.erase(turn - 300)
	return true


func _load_bots(states: Array) -> void:
	for i in bots.size():
		bots[i].load(states[i])


func _check(t: int, team: int, sum: int) -> void:
	if t <= _sync_turn:
		return
	if not _checks.has(t):
		_checks[t] = {}
	var got: Dictionary = _checks[t]
	got[team] = sum
	for p in players:
		if not got.has(p) and not _gone.has(p):
			return
	for p: int in got:
		if got[p] != got[0]:
			_need_sync = true
	_checks.erase(t)


func _receive(from: int, m: Array) -> void:
	if m.size() == 4 and m[0] == "i" and m[1] is int and m[2] is int and m[3] is Array:
		var team: int = m[2]
		if my == 0:
			team = from  # 名乗りは信用せず、つながっている相手で決める
			if _gone.has(team):
				return
		if team < 0 or team >= players or team == my or m[1] < turn or m[1] >= turn + 1000:
			return
		_row(m[1])[team] = m[3]
		if my == 0:
			net.relay(["i", m[1], team, m[3]], from)
	elif m.size() == 3 and m[0] == "c" and m[1] is int and m[2] is int:
		if my == 0:
			_check(m[1], from, m[2])
	elif m.size() == 2 and m[0] == "g" and m[1] is int:
		if my != 0:
			newly_left.append(m[1])
	elif m.size() == 5 and m[0] == "s" and my != 0:
		# 食い違ったときは、部屋を作った人の状態に合わせる
		var raw: PackedByteArray = (m[2] as PackedByteArray).decompress(m[3], FileAccess.COMPRESSION_ZSTD)
		sim.from_data(bytes_to_var(raw))
		_load_bots(m[4])
		turn = m[1]
		tick = 0
		_sync_turn = turn
		resyncs += 1
		synced = true
