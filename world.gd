extends RefCounted
## マップ(タイル)の生成、通行判定、経路(流れ場)。

const Defs := preload("res://defs.gd")

const N := 128
const TS := 48.0
const SIZE := N * TS

enum { GRASS, WATER, FORD, ROCK, TREE, STONE, FIELD, DEPOSIT, ORE }

var tiles := PackedByteArray()
var amount := PackedInt32Array()   # 木・石の残量
var deposit_res := {}              # tile index -> 資源の種類 (鉱床の左上)
var occupied := PackedInt32Array() # 建物ID (0 = なし)
var starts: Array[Vector2i] = [Vector2i(20, 107), Vector2i(107, 20)]
var version := 0                   # 通行状態が変わるたびに増える
var removed_trees: Array[int] = [] # 描画の更新待ち

var _fields := {}                  # goal tile -> {ver, dist, time}
var _field_order: Array[int] = []
var _open := PackedByteArray()
var _open_ver := -1
var budget := 3
var clock := 0        # ゲーム内の時刻(ミリ秒)
var fields_built := 0

const _STRAIGHT: Array[int] = [1, -1, N, -N]
const _DIAG_X: Array[int] = [1, 1, -1, -1]
const _DIAG_Y: Array[int] = [N, -N, N, -N]


func idx(x: int, y: int) -> int:
	return y * N + x


func inside(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < N and y < N


func tile_of(p: Vector2) -> Vector2i:
	return Vector2i(clampi(int(p.x / TS), 0, N - 1), clampi(int(p.y / TS), 0, N - 1))


func center(x: int, y: int) -> Vector2:
	return Vector2((x + 0.5) * TS, (y + 0.5) * TS)


func passable_tile(x: int, y: int) -> bool:
	if x < 0 or y < 0 or x >= N or y >= N:
		return false
	var i := y * N + x
	if occupied[i] != 0:
		return false
	var t := tiles[i]
	return t == GRASS or t == FORD or t == FIELD or t == DEPOSIT


func passable(p: Vector2) -> bool:
	return passable_tile(int(floor(p.x / TS)), int(floor(p.y / TS)))


const STARTS_2: Array[Vector2i] = [Vector2i(20, 107), Vector2i(107, 20)]
const STARTS_4: Array[Vector2i] = [Vector2i(20, 107), Vector2i(107, 20), Vector2i(20, 20), Vector2i(107, 107)]


## players が3以上なら、四隅に拠点がある上下左右対称の地図を作る
func generate(seed_value: int, open_field := false, players := 2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	tiles.resize(N * N)
	tiles.fill(GRASS)
	amount.resize(N * N)
	amount.fill(0)
	occupied.resize(N * N)
	occupied.fill(0)
	deposit_res.clear()
	_fields.clear()
	_field_order.clear()

	var forest := FastNoiseLite.new()
	forest.seed = seed_value
	forest.frequency = 0.07
	var hill := FastNoiseLite.new()
	hill.seed = seed_value + 7
	hill.frequency = 0.05

	starts.assign(STARTS_4 if players > 2 else STARTS_2)
	if players > 2:
		_generate_quad(forest, hill, rng, open_field)
		return

	# 点対称に作って両者を公平にする
	for y in N:
		for x in N:
			if y * N + x >= (N * N) / 2:
				continue
			var t := GRASS
			if forest.get_noise_2d(x, y) > (0.55 if open_field else 0.28):
				t = TREE
			elif hill.get_noise_2d(x, y) > (0.62 if open_field else 0.48):
				t = ROCK
			_put_sym(x, y, t)

	if not open_field:
		# 左上から右下へ流れる川と3か所の浅瀬
		for y in N:
			for x in N:
				var d := float(x - y) + sin(float(x + y) * 0.09) * 4.0 * signf(float(x + y) - 127.0)
				if absf(d) < 3.0:
					var along := x + y
					var ford := absi(along - 127) < 9 or absi(along - 57) < 7 or absi(along - 197) < 7
					_put(x, y, FORD if ford else WATER)
				elif absf(d) < 5.0 and tiles[idx(x, y)] != GRASS:
					_put(x, y, GRASS)

	for team in 2:
		var s := starts[team]
		var dir := 1 if team == 0 else -1
		_clear_circle(s.x, s.y, 15)
		if open_field:
			continue
		# 拠点の近くの森と石と鉱床
		_blob(s.x - 11 * dir, s.y - 9 * dir, 5, TREE, rng)
		_blob(s.x + 13 * dir, s.y + 8 * dir, 5, TREE, rng)
		_blob(s.x + 10 * dir, s.y - 11 * dir, 3, STONE, rng)
		_deposit(s.x - 9 * dir, s.y + 6 * dir, Defs.GOLD)
		_deposit(s.x - 4 * dir, s.y + 9 * dir, Defs.IRON)
		_deposit(s.x + 2 * dir, s.y + 10 * dir, Defs.COAL)

	if not open_field:
		for p: Array in [[24, 62, Defs.GOLD], [62, 100, Defs.IRON], [40, 42, Defs.COAL]]:
			_clear_circle(p[0], p[1], 4)
			_deposit(p[0], p[1], p[2])
			_clear_circle(N - 2 - p[0], N - 2 - p[1], 4)
			_deposit(N - 2 - p[0], N - 2 - p[1], p[2])
		# 町のすぐそばの森・石・金(開始した画面に見える距離)
		for team in 2:
			var s := starts[team]
			var dir := 1 if team == 0 else -1
			_blob(s.x - 9 * dir, s.y - 2 * dir, 3, TREE, rng)
			_blob(s.x + 9 * dir, s.y - 1 * dir, 2, STONE, rng)
			_blob(s.x + 6 * dir, s.y - 7 * dir, 2, ORE, rng)
		# 地図のあちこちの森・石・金(両者に同じだけ)
		for p: Array in [[14, 70, TREE, 4], [36, 84, TREE, 4], [50, 112, TREE, 3], [12, 44, STONE, 3], [46, 74, STONE, 2],
				[58, 118, STONE, 3], [30, 56, ORE, 2], [54, 88, ORE, 2], [10, 90, ORE, 2]]:
			_blob_sym(p[0], p[1], p[3], p[2], rng)

		# 拠点間の通路を確保する
		_carve(starts[0], Vector2i(63, 63))
		_carve(starts[1], Vector2i(64, 64))
	version += 1


func _generate_quad(forest: FastNoiseLite, hill: FastNoiseLite, rng: RandomNumberGenerator, open_field: bool) -> void:
	for y in N / 2:
		for x in N / 2:
			var t := GRASS
			if forest.get_noise_2d(x, y) > (0.55 if open_field else 0.3):
				t = TREE
			elif hill.get_noise_2d(x, y) > (0.62 if open_field else 0.5):
				t = ROCK
			for p: Vector2i in [Vector2i(x, y), Vector2i(N - 1 - x, y), Vector2i(x, N - 1 - y), Vector2i(N - 1 - x, N - 1 - y)]:
				_put(p.x, p.y, t)
	for s in starts:
		_clear_circle(s.x, s.y, 15)
		if open_field:
			continue
		# 拠点から見た向き(地図の外側へ向かって左右と上下を反転)
		var sx := 1 if s.x < N / 2 else -1
		var sy := 1 if s.y > N / 2 else -1
		_blob(s.x - 11 * sx, s.y - 9 * sy, 5, TREE, rng)
		_blob(s.x + 13 * sx, s.y + 8 * sy, 5, TREE, rng)
		_blob(s.x + 10 * sx, s.y - 11 * sy, 3, STONE, rng)
		_deposit(s.x - 9 * sx, s.y + 6 * sy, Defs.GOLD)
		_deposit(s.x - 4 * sx, s.y + 9 * sy, Defs.IRON)
		_deposit(s.x + 2 * sx, s.y + 10 * sy, Defs.COAL)
		_blob(s.x - 9 * sx, s.y - 2 * sy, 3, TREE, rng)
		_blob(s.x + 9 * sx, s.y - 1 * sy, 2, STONE, rng)
		_blob(s.x + 6 * sx, s.y - 7 * sy, 2, ORE, rng)
	if not open_field:
		for p: Array in [[40, 62, Defs.GOLD], [62, 36, Defs.IRON], [44, 44, Defs.COAL]]:
			for q: Vector2i in [Vector2i(p[0], p[1]), Vector2i(N - 2 - p[0], p[1]), Vector2i(p[0], N - 2 - p[1]), Vector2i(N - 2 - p[0], N - 2 - p[1])]:
				_clear_circle(q.x, q.y, 4)
				_deposit(q.x, q.y, p[2])
		for s in starts:
			_carve(s, Vector2i(63 if s.x < N / 2 else 64, 63 if s.y < N / 2 else 64))
	version += 1


func _put(x: int, y: int, t: int) -> void:
	if not inside(x, y):
		return
	var i := idx(x, y)
	tiles[i] = t
	amount[i] = 60 if t == TREE else (400 if t == STONE else (500 if t == ORE else 0))


func _put_sym(x: int, y: int, t: int) -> void:
	_put(x, y, t)
	_put(N - 1 - x, N - 1 - y, t)


func _clear_circle(cx: int, cy: int, r: int) -> void:
	for y in range(cy - r, cy + r + 1):
		for x in range(cx - r, cx + r + 1):
			if inside(x, y) and Vector2(x - cx, y - cy).length() <= r:
				if tiles[idx(x, y)] != WATER and tiles[idx(x, y)] != FORD:
					_put(x, y, GRASS)


func _blob(cx: int, cy: int, r: int, t: int, rng: RandomNumberGenerator) -> void:
	for y in range(cy - r, cy + r + 1):
		for x in range(cx - r, cx + r + 1):
			if inside(x, y) and Vector2(x - cx, y - cy).length() <= r + rng.randf_range(-1.2, 0.6):
				_put(x, y, t)


## 両者の側に同じ形で置く。川と鉱床には重ねない
func _blob_sym(cx: int, cy: int, r: int, t: int, rng: RandomNumberGenerator) -> void:
	for y in range(cy - r, cy + r + 1):
		for x in range(cx - r, cx + r + 1):
			if Vector2(x - cx, y - cy).length() > r + rng.randf_range(-1.0, 0.5):
				continue
			for p: Vector2i in [Vector2i(x, y), Vector2i(N - 1 - x, N - 1 - y)]:
				if inside(p.x, p.y) and tiles[idx(p.x, p.y)] in [GRASS, TREE, ROCK]:
					_put(p.x, p.y, t)


func _deposit(x: int, y: int, res: int) -> void:
	for dy in 2:
		for dx in 2:
			_put(x + dx, y + dy, DEPOSIT)
	deposit_res[idx(x, y)] = res


func _carve(a: Vector2i, b: Vector2i) -> void:
	var steps := maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in steps + 1:
		var p := Vector2(a).lerp(Vector2(b), float(i) / steps)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var x := int(p.x) + dx
				var y := int(p.y) + dy
				if inside(x, y):
					var t := tiles[idx(x, y)]
					if t == TREE or t == ROCK:
						_put(x, y, GRASS)


## 木や石を取り尽くしたら草地にする
func take(i: int, n: int) -> int:
	var got := mini(n, amount[i])
	amount[i] -= got
	if amount[i] <= 0 and (tiles[i] == TREE or tiles[i] == STONE or tiles[i] == ORE):
		tiles[i] = GRASS
		removed_trees.append(i)
		version += 1
	return got


func can_place(x: int, y: int, w: int, h: int) -> bool:
	for dy in h:
		for dx in w:
			if not inside(x + dx, y + dy):
				return false
			var i := idx(x + dx, y + dy)
			if occupied[i] != 0 or (tiles[i] != GRASS and tiles[i] != FIELD):
				return false
	return true


## (x,y) が属する鉱床の左上。なければ -1
func deposit_at(x: int, y: int) -> int:
	for dy in 2:
		for dx in 2:
			if inside(x - dx, y - dy) and deposit_res.has(idx(x - dx, y - dy)):
				return idx(x - dx, y - dy)
	return -1


## from の近くで通れるタイルを持つ資源タイルを探す
func find_resource(from: Vector2, kind: int, radius: int) -> int:
	var c := tile_of(from)
	var best := -1
	var best_d := 1e18
	for r in range(1, radius + 1):
		for y in range(c.y - r, c.y + r + 1):
			var edge := y == c.y - r or y == c.y + r
			var x := c.x - r
			while x <= c.x + r:
				if inside(x, y) and tiles[idx(x, y)] == kind and _has_open_neighbor(x, y):
					var d := from.distance_squared_to(center(x, y))
					if d < best_d:
						best_d = d
						best = idx(x, y)
				x += 1 if edge else 2 * r
		if best >= 0:
			return best
	return best


func _has_open_neighbor(x: int, y: int) -> bool:
	return passable_tile(x - 1, y) or passable_tile(x + 1, y) or passable_tile(x, y - 1) or passable_tile(x, y + 1)


func nearest_open(p: Vector2) -> Vector2:
	if passable(p):
		return p
	var c := tile_of(p)
	for r in range(1, 12):
		var best := Vector2.INF
		for y in range(c.y - r, c.y + r + 1):
			for x in range(c.x - r, c.x + r + 1):
				if passable_tile(x, y) and p.distance_squared_to(center(x, y)) < p.distance_squared_to(best):
					best = center(x, y)
		if best != Vector2.INF:
			return best
	return p


func clear_line(a: Vector2, b: Vector2) -> bool:
	var d := a.distance_to(b)
	var steps := int(d / (TS * 0.5)) + 1
	for i in range(1, steps + 1):
		if not passable(a.lerp(b, float(i) / steps)):
			return false
	return true


func reset_cache() -> void:
	_fields.clear()
	_field_order.clear()
	_open_ver = -1


## 目的地タイルへの距離地図(幅優先探索)。大軍でも1回の計算で全員が使える。
## 1ステップに計算できる回数には上限があり、超えたら古い地図か空を返す。
func field_to(goal: int) -> PackedInt32Array:
	var f: Dictionary = _fields.get(goal, {})
	var now := clock
	if not f.is_empty() and (f["ver"] == version or now - int(f["time"]) < 4000):
		return f["dist"]
	if budget <= 0:
		return f.get("dist", PackedInt32Array())
	budget -= 1
	fields_built += 1
	if _open_ver != version:
		_open_ver = version
		_open.resize(N * N)
		for y in N:
			for x in N:
				_open[y * N + x] = 1 if x > 0 and y > 0 and x < N - 1 and y < N - 1 and passable_tile(x, y) else 0
	var dist := PackedInt32Array()
	dist.resize(N * N)
	dist.fill(1 << 28)
	# 距離は最大14ずつ増えるので、16個の輪になった待ち行列で足りる
	var buckets: Array = []
	for i in 16:
		buckets.append(PackedInt32Array())
	buckets[0].append(goal)
	dist[goal] = 0
	var d := 0
	var pending := 1
	while pending > 0:
		var cur: PackedInt32Array = buckets[d & 15]
		buckets[d & 15] = PackedInt32Array()
		pending -= cur.size()
		for i in cur:
			if dist[i] != d or (i % N) == 0 or (i % N) == N - 1 or i < N or i >= N * N - N:
				continue
			var nd := d + 10
			for o in _STRAIGHT:
				var ni: int = i + o
				if _open[ni] == 1 and nd < dist[ni]:
					dist[ni] = nd
					buckets[nd & 15].append(ni)
					pending += 1
			nd = d + 14
			for k in 4:
				var ox: int = _DIAG_X[k]
				var oy: int = _DIAG_Y[k]
				var ni := i + ox + oy
				if nd < dist[ni] and _open[ni] == 1 and _open[i + ox] == 1 and _open[i + oy] == 1:
					dist[ni] = nd
					buckets[nd & 15].append(ni)
					pending += 1
		d += 1
	if not _fields.has(goal):
		_field_order.append(goal)
		if _field_order.size() > 96:
			_fields.erase(_field_order.pop_front())
	_fields[goal] = {"ver": version, "dist": dist, "time": now}
	return dist


## pos から goal に向かうための次の通過点
func waypoint(pos: Vector2, goal: Vector2) -> Vector2:
	if pos.distance_squared_to(goal) < 384.0 * 384.0 and clear_line(pos, goal):
		return goal
	var g := tile_of(nearest_open(goal))
	# 近い目的地は同じ地図を共有する
	var shared := Vector2i(g.x / 4 * 4 + 2, g.y / 4 * 4 + 2)
	if passable_tile(shared.x, shared.y):
		g = shared
	var dist := field_to(idx(g.x, g.y))
	if dist.is_empty():
		return goal
	var c := tile_of(pos)
	var best := dist[idx(c.x, c.y)]
	var bx := c.x
	var by := c.y
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if not passable_tile(c.x + dx, c.y + dy):
				continue
			if dx != 0 and dy != 0 and (not passable_tile(c.x + dx, c.y) or not passable_tile(c.x, c.y + dy)):
				continue
			var v := dist[idx(c.x + dx, c.y + dy)]
			if v < best:
				best = v
				bx = c.x + dx
				by = c.y + dy
	if bx == c.x and by == c.y:
		return goal
	return center(bx, by)
