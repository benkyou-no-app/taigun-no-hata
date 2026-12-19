extends Node2D
## 戦場の描画。全部の絵を1回の描画(MultiMesh)にまとめて大軍でも軽くする。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")
const Sim := preload("res://sim.gd")
const Art := preload("res://art.gd")

const CAPACITY := 16000
const ROWS := 1600  # y座標の並べ替え用
const STRIDE := 12

var sim: Sim
var art: Art
var cam: Camera2D
var alpha := 0.0

var selection := {}            # Unit -> true
var sel_building: Sim.Building = null
var drag_rect := Rect2()
var ghost := {}                # 建設予定の表示
var arrow: Array = []          # 向き指定の矢印 [from, to]
var markers: Array = []        # [pos, 残り時間, 色]

var _mm: MultiMesh
var _buf := PackedFloat32Array()
var _rows: Array = []
var _count := 0
var _effects: Array = []       # [name, pos, age, life, vel, flip]
var _corpses: Array = []       # [name, pos, age]
var _smoke_t := 0.0
var _mmi: MultiMeshInstance2D
var _overlay: Node2D
var _uv := {}


func setup(s: Sim, a: Art, camera: Camera2D) -> void:
	sim = s
	art = a
	cam = camera
	art.build_ground(sim.world)
	var floor_rect := art.ground_node()
	floor_rect.show_behind_parent = true
	add_child(floor_rect)
	_add_tint()

	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_2D
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = CAPACITY
	_mm.visible_instance_count = 0
	_buf.resize(CAPACITY * STRIDE)
	_mmi = MultiMeshInstance2D.new()
	_mmi.multimesh = _mm
	_mmi.texture = art.atlas
	var shader := Shader.new()
	shader.code = """
shader_type canvas_item;
void vertex() {
	vec2 uv = UV;
	uv.y = 1.0 - uv.y;
	if (VERTEX.y < 0.0) { uv.y = 0.0; } else { uv.y = 1.0; }
	uv.x = VERTEX.x < 0.0 ? 0.0 : 1.0;
	UV = INSTANCE_CUSTOM.xy + uv * INSTANCE_CUSTOM.zw;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	_mmi.material = mat
	_mm.custom_aabb = AABB(Vector3.ZERO, Vector3(World.SIZE, World.SIZE, 1))
	add_child(_mmi)
	_overlay = Node2D.new()
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)

	for name: String in art.rects:
		var r: Rect2i = art.rects[name]
		_uv[name] = [float(r.position.x) / Art.ATLAS_W, float(r.position.y) / Art.ATLAS_H,
			float(r.size.x) / Art.ATLAS_W, float(r.size.y) / Art.ATLAS_H,
			r.size.x * Art.TEXEL, r.size.y * Art.TEXEL]
	_rows.resize(ROWS)
	for i in ROWS:
		_rows[i] = []


## 画面の端を少し暗くして、色を温かくする
func _add_tint() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := Shader.new()
	shader.code = """
shader_type canvas_item;
void fragment() {
	float d = distance(UV, vec2(0.5));
	float v = smoothstep(0.38, 0.75, d) * 0.42;
	COLOR = vec4(mix(vec3(1.0, 0.72, 0.35), vec3(0.05, 0.03, 0.08), smoothstep(0.2, 0.55, d)), v + 0.035);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	rect.material = mat
	layer.add_child(rect)


## 足元(下端の中央)を基準に絵を置く予約をする
func _put(name: String, foot: Vector2, flip := false, sort_y := -1.0) -> void:
	var row := clampi(int((foot.y if sort_y < 0.0 else sort_y) * ROWS / World.SIZE), 0, ROWS - 1)
	_rows[row].append(_uv[name])
	_rows[row].append(foot)
	_rows[row].append(flip)


func _emit(u: Array, foot: Vector2, flip: bool) -> void:
	if _count >= CAPACITY:
		return
	var i := _count * STRIDE
	var w: float = u[4]
	var h: float = u[5]
	_buf[i] = -w if flip else w
	_buf[i + 1] = 0.0
	_buf[i + 3] = foot.x
	_buf[i + 4] = 0.0
	_buf[i + 5] = h
	_buf[i + 7] = foot.y - h * 0.5
	_buf[i + 8] = u[0]
	_buf[i + 9] = u[1]
	_buf[i + 10] = u[2]
	_buf[i + 11] = u[3]
	_count += 1


func handle_events(delta: float) -> void:
	for e: Array in sim.events:
		match e[0]:
			"musket":
				var dir: Vector2 = (e[2] as Vector2).normalized()
				var p: Vector2 = e[1] + dir * 18.0 + Vector2(0, -16)
				if _effects.size() < 1500:
					_effects.append(["flash", p, 0.0, 0.1, Vector2.ZERO, dir.x < 0])
					_effects.append(["smoke0", p + dir * 8.0, 0.0, 1.4, dir * 14.0 + Vector2(6, -5), false])
			"cannon":
				var dir: Vector2 = (e[2] as Vector2).normalized()
				for i in 5:
					_effects.append(["smoke1", e[1] + dir * (24.0 + i * 9.0) + Vector2(0, -10), 0.0, 2.2, dir * (30.0 - i * 4.0), false])
			"boom":
				_effects.append(["boom", e[1], 0.0, 0.3, Vector2.ZERO, false])
				_effects.append(["smoke2", e[1], 0.1, 1.8, Vector2(8, -10), false])
			"die":
				_corpses.append(["corpse%d" % e[2], e[1], 0.0])
				if _corpses.size() > 1200:
					_corpses.pop_front()
			"ruin":
				_corpses.append(["rubble", e[1] + Vector2(0, 30), -60.0])
				for i in 6:
					_effects.append(["smoke2", e[1] + Vector2(randf_range(-60, 60), randf_range(-40, 40)), 0.0, 3.0, Vector2(4, -12), false])
			"ground":
				art.update_ground(sim.world, e[1], e[2], e[3], e[4])
	if not sim.world.removed_trees.is_empty():
		for i: int in sim.world.removed_trees:
			art.paint_tile(sim.world, i % World.N, i / World.N)
		art.ground.update(art.ground_img)
		sim.world.removed_trees.clear()

	var k := _effects.size() - 1
	while k >= 0:
		var f: Array = _effects[k]
		f[2] += delta
		f[1] += f[4] * delta
		if f[2] >= f[3]:
			_effects[k] = _effects[-1]
			_effects.pop_back()
		k -= 1
	for c: Array in _corpses:
		c[2] += delta
	while not _corpses.is_empty() and _corpses[0][2] > 45.0:
		_corpses.pop_front()
	for m: Array in markers:
		m[1] -= delta
	while not markers.is_empty() and markers[0][1] <= 0.0:
		markers.pop_front()


func view_rect() -> Rect2:
	var size := get_viewport_rect().size / cam.zoom
	return Rect2(cam.position - size * 0.5, size)


func _chimney(b: Sim.Building, corner: Vector2) -> void:
	var at := Vector2.ZERO
	match b.type:
		Defs.HOUSE:
			at = Vector2(b.w * 24 - 11.5, 10)
		Defs.FOUNDRY:
			at = Vector2(b.w * 24 - 15, 3)
		Defs.SMITHY:
			at = Vector2(14, 4)
		_:
			return
	_effects.append(["smoke1", corner + at * Art.TEXEL, 0.0, 2.6, Vector2(9, -16), false])


func refresh() -> void:
	var view := view_rect().grow(120.0)
	_count = 0

	# 地面に落ちている物は先に描く
	for c: Array in _corpses:
		if view.has_point(c[1]):
			_emit(_uv[c[0]], c[1], false)

	var w := sim.world
	var x0 := maxi(0, int(view.position.x / World.TS))
	var x1 := mini(World.N - 1, int(view.end.x / World.TS))
	var y0 := maxi(0, int(view.position.y / World.TS))
	var y1 := mini(World.N - 1, int(view.end.y / World.TS))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var i := y * World.N + x
			var t := w.tiles[i]
			if t == World.TREE or t == World.STONE or t == World.ROCK or t == World.ORE:
				var mix := absi((x * 73856093) ^ (y * 19349663))
				var foot := Vector2((x + 0.5) * World.TS + mix % 17 - 8, (y + 0.9) * World.TS + (mix / 17) % 11 - 5)
				var flip := (mix / 7) % 2 == 0
				if t == World.TREE:
					# 針葉樹と広葉樹はまとまって生える。紅葉はまれ
					var kind := (mix / 3) % 3
					if (x / 9 + y / 7) % 3 == 0:
						kind = 4 + mix % 2
					elif mix % 29 == 0:
						kind = 3
					_put("tree%d" % kind, foot, flip)
				else:
					_put(("stone%d" if t == World.STONE else ("ore%d" if t == World.ORE else "rock%d")) % (mix % 3), foot, flip)
			elif t == World.DEPOSIT and w.deposit_res.has(i) and w.occupied[i] == 0:
				_emit(_uv["dep%d" % w.deposit_res[i]], Vector2((x + 1) * World.TS, (y + 1.85) * World.TS), false)

	var smoke := Time.get_ticks_msec() / 1000.0 > _smoke_t
	if smoke:
		_smoke_t = Time.get_ticks_msec() / 1000.0 + 0.7
	for b in sim.buildings:
		if b.dead:
			continue
		var bottom := (b.y + b.h) * World.TS
		var foot := Vector2((b.x + b.w * 0.5) * World.TS, bottom)
		if not view.grow(200.0).has_point(foot):
			continue
		if b.done:
			var sprite := "b%d_%d" % [b.team, b.type]
			_put(sprite, foot, false, bottom - 16.0)
			var frame := int(Time.get_ticks_msec() / 140 + b.id)
			var rect: Rect2i = art.rects[sprite]
			var corner := foot - Vector2(rect.size.x * 0.5, rect.size.y) * Art.TEXEL
			for at: Vector2 in art.flags.get(sprite, []):
				_put("flag%d_%d" % [b.team, frame % 4], corner + (at + Vector2(7, 10)) * Art.TEXEL, false, bottom - 15.0)
			if b.type == Defs.MILL:
				_put("sail%d" % (int(Time.get_ticks_msec() / 170) % 4), Vector2(foot.x, bottom - 30.0), false, bottom - 14.0)
			if smoke:
				_chimney(b, corner)
		else:
			for dy in b.h:
				for dx in b.w:
					_emit(_uv["site"], Vector2((b.x + dx + 0.5) * World.TS, (b.y + dy + 1) * World.TS), false)

	var anim := int(Time.get_ticks_msec() / 180)
	for u in sim.units:
		if u.dead or u.hidden:
			continue
		var p := u.prev.lerp(u.pos, alpha)
		if not view.has_point(p):
			continue
		var frame := 0
		if u.flash > 0.0:
			frame = 2
		elif u.moving and (anim + u.id) % 2 == 0:
			frame = 1
		var bob := -2.0 if u.moving and frame == 1 else 0.0
		_put("u%d_%d_%d" % [u.team, u.type, frame], p + Vector2(0, 6 + bob), u.face < 0.0)

	for row: Array in _rows:
		var k := 0
		var n := row.size()
		while k < n:
			_emit(row[k], row[k + 1], row[k + 2])
			k += 3
		row.clear()

	for ball: Dictionary in sim.balls:
		var f: float = clampf(ball["t"] / ball["dur"], 0.0, 1.0)
		var p: Vector2 = (ball["from"] as Vector2).lerp(ball["to"], f)
		p.y -= sin(f * PI) * 50.0 + 10.0
		_emit(_uv["ball"], p, false)
	for f: Array in _effects:
		if view.has_point(f[1]):
			var name: String = f[0]
			var half: float = _uv[name][5] * 0.5
			_emit(_uv[name], f[1] + Vector2(0, half), f[5])

	_mm.buffer = _buf
	_mm.visible_instance_count = _count
	_overlay.queue_redraw()


func _draw_overlay() -> void:
	var o := _overlay
	var view := view_rect().grow(40.0)
	var line := 1.5 / cam.zoom.x
	var shown := 0
	for u: Sim.Unit in selection:
		if u.dead or u.hidden:
			continue
		var p := u.prev.lerp(u.pos, alpha)
		if not view.has_point(p):
			continue
		var w := 24.0 if Defs.mounted(u.type) or u.type == Defs.CANNON else 16.0
		o.draw_rect(Rect2(p + Vector2(-w * 0.5, 6), Vector2(w, 3)), Color(0.3, 1.0, 0.4, 0.85))
		var full: float = Defs.UNITS[u.type]["hp"]
		if u.hp < full:
			o.draw_rect(Rect2(p + Vector2(-w * 0.5, 10), Vector2(w * u.hp / full, 2.5)), Color(1.0, 0.85, 0.2))
		shown += 1
		if shown > 1500:
			break
	for b in sim.buildings:
		if b.dead:
			continue
		var full: float = Defs.BUILDINGS[b.type]["hp"]
		var r := Rect2(Vector2(b.x, b.y) * World.TS, Vector2(b.w, b.h) * World.TS)
		if b == sel_building:
			o.draw_rect(r, Color(0.3, 1.0, 0.4), false, line * 2.0)
			if b.done and not Defs.BUILDINGS[b.type]["trains"].is_empty():
				o.draw_line(b.center(), b.rally, Color(1, 1, 1, 0.5), line)
				o.draw_circle(b.rally, 6.0, Color(1, 1, 1, 0.7))
		if b.hp < full or b == sel_building:
			o.draw_rect(Rect2(r.position + Vector2(0, -12), Vector2(r.size.x, 6)), Color(0, 0, 0, 0.6))
			o.draw_rect(Rect2(r.position + Vector2(0, -12), Vector2(r.size.x * b.hp / full, 6)), Defs.TEAM_COLORS[b.team].lightened(0.2))
	for m: Array in markers:
		o.draw_arc(m[0], 6.0 + m[1] * 18.0, 0, TAU, 24, m[2], line * 2.0)
	if not ghost.is_empty():
		var r: Rect2 = ghost["rect"]
		var c := Color(0.3, 1.0, 0.4, 0.35) if ghost["ok"] else Color(1.0, 0.2, 0.2, 0.35)
		o.draw_rect(r, c)
		o.draw_rect(r, c.lightened(0.4), false, line)
	if arrow.size() == 2 and arrow[0].distance_to(arrow[1]) > 20.0:
		var a: Vector2 = arrow[0]
		var d: Vector2 = (arrow[1] - a).normalized()
		o.draw_line(a, a + d * 80.0, Color(1, 1, 0.6), line * 2.5)
		o.draw_line(a + d * 80.0, a + d * 62.0 + d.orthogonal() * 12.0, Color(1, 1, 0.6), line * 2.5)
		o.draw_line(a + d * 80.0, a + d * 62.0 - d.orthogonal() * 12.0, Color(1, 1, 0.6), line * 2.5)
		o.draw_line(a - d.orthogonal() * 60.0, a + d.orthogonal() * 60.0, Color(1, 1, 0.6, 0.6), line * 2.0)
	if drag_rect.size != Vector2.ZERO:
		o.draw_rect(drag_rect, Color(0.4, 1.0, 0.5, 0.12))
		o.draw_rect(drag_rect, Color(0.5, 1.0, 0.6, 0.9), false, line)
