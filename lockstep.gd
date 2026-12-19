extends RefCounted
## 2台で同じゲームを進める(ロックステップ方式)。
## 送るのは「命令」だけ。両方の命令がそろってから同じ順番で実行するので、何千人いても通信は軽い。

const Sim := preload("res://sim.gd")
const Net := preload("res://net.gd")

const TICKS := 2   # 1ターン = 0.1秒
const DELAY := 3   # 命令が実行されるまでのターン数
const CHECK := 20  # 何ターンごとに食い違いを調べるか

var sim: Sim
var net: Net
var my := 0
var turn := 0
var tick := 0
var acc := 0.0
var waiting := 0.0   # 相手を待っている秒数
var resyncs := 0
var synced := false  # この更新で状態を入れ直した(画面側の作り直し用)

var _pending: Array = []
var _inputs := {}    # ターン -> [蒼の命令, 紅の命令]
var _checks := {}
var _sent := DELAY - 1
var _need_sync := false
var _sync_turn := -1


func setup(s: Sim, n: Net, team: int) -> void:
	sim = s
	net = n
	my = team
	for t in DELAY:
		_inputs[t] = [[], []]


func issue(cmd: Array) -> void:
	_pending.append(cmd)


func alpha() -> float:
	return clampf(acc / Sim.DT, 0.0, 1.0)


func update(delta: float) -> void:
	net.poll(delta)
	while not net.inbox.is_empty():
		_receive(net.inbox.pop_front())
	if net.state != "connected":
		return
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
		acc -= Sim.DT
		n += 1
		tick += 1
		if tick >= TICKS:
			tick = 0
			turn += 1


func _row(t: int) -> Array:
	if not _inputs.has(t):
		_inputs[t] = [null, null]
	return _inputs[t]


func _begin_turn() -> bool:
	while _sent < turn + DELAY:
		_sent += 1
		var mine := _pending.duplicate()
		_row(_sent)[my] = mine
		net.send(["i", _sent, mine])
		_pending.clear()
	var row := _row(turn)
	if row[0] == null or row[1] == null:
		return false
	if _need_sync and my == 0:
		_need_sync = false
		_sync_turn = turn
		var data := var_to_bytes(sim.to_data())
		sim.from_data(bytes_to_var(data))
		net.send(["s", turn, data.compress(FileAccess.COMPRESSION_ZSTD), data.size()])
		resyncs += 1
		synced = true
	if turn % CHECK == 0:
		var sum := sim.checksum()
		_check(turn, my, sum)
		net.send(["c", turn, sum])
	for team in 2:
		for cmd: Variant in row[team]:
			if cmd is Array and not cmd.is_empty():
				sim.apply(team, cmd)
	_inputs.erase(turn - 300)
	return true


func _check(t: int, team: int, sum: int) -> void:
	if t <= _sync_turn:
		return
	if not _checks.has(t):
		_checks[t] = [null, null]
	_checks[t][team] = sum
	if _checks[t][0] != null and _checks[t][1] != null:
		if _checks[t][0] != _checks[t][1]:
			_need_sync = true
		_checks.erase(t)


func _receive(m: Array) -> void:
	if m.size() == 3 and m[0] == "i" and m[1] is int and m[2] is Array:
		if m[1] >= turn and m[1] < turn + 1000:
			_row(m[1])[1 - my] = m[2]
	elif m.size() == 3 and m[0] == "c" and m[1] is int and m[2] is int:
		_check(m[1], 1 - my, m[2])
	elif m.size() == 4 and m[0] == "s" and my == 1:
		# 食い違ったときは、部屋を作った人の状態に合わせる
		var raw: PackedByteArray = (m[2] as PackedByteArray).decompress(m[3], FileAccess.COMPRESSION_ZSTD)
		sim.from_data(bytes_to_var(raw))
		turn = m[1]
		tick = 0
		_sync_turn = turn
		_checks.clear()
		resyncs += 1
		synced = true
