extends RefCounted
## ドット絵をプログラムで描く(素材ファイルは使わない)。

const Defs := preload("res://defs.gd")
const World := preload("res://world.gd")

const ATLAS_W := 1024
const ATLAS_H := 3072
const TEXEL := 2.0  # 絵の1ドット = ゲーム内2ピクセル

var img: Image
var atlas: ImageTexture
var rects := {}  # 名前 -> Rect2i
var flags := {}  # 建物の絵の名前 -> 旗を掲げる位置
var ground_img: Image
var ground: ImageTexture
var rng := RandomNumberGenerator.new()

var _x := 0
var _y := 0
var _row := 0
var _o := Vector2i.ZERO
var _s := Vector2i.ZERO


func build_atlas() -> void:
	rng.seed = 12345
	img = Image.create_empty(ATLAS_W, ATLAS_H, false, Image.FORMAT_RGBA8)
	for team in Defs.MAX_TEAMS:
		for type in Defs.UNIT_COUNT:
			for f in 3:
				_unit(team, type, f)
		for type in Defs.BUILDINGS.size():
			_building(team, type)
	for i in 6:
		_tree(i)
	for i in 3:
		_stone(i)
		_ore(i)
		_rock(i)
	for i in 4:
		_sails(i)
		for team in Defs.MAX_TEAMS:
			_flags(team, i)
	for res in [Defs.GOLD, Defs.IRON, Defs.COAL]:
		_deposit_icon(res)
	_site()
	_misc()
	for name: String in rects:
		if name.begins_with("u") or name.begins_with("b") or name.begins_with("tree") or name.begins_with("stone") or name.begins_with("ore") \
				or name.begins_with("rock") or name.begins_with("dep") or name.begins_with("sail") or name.begins_with("flag"):
			_outline(rects[name])
	atlas = ImageTexture.create_from_image(img)


func _begin(name: String, w: int, h: int) -> void:
	if _x + w + 2 > ATLAS_W:
		_x = 0
		_y += _row + 2
		_row = 0
	assert(_y + h <= ATLAS_H, "atlas full")
	_o = Vector2i(_x, _y)
	_s = Vector2i(w, h)
	rects[name] = Rect2i(_o, _s)
	_x += w + 2
	_row = maxi(_row, h)


func _px(x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < _s.x and y < _s.y:
		img.set_pixel(_o.x + x, _o.y + y, c)


func _r(x: int, y: int, w: int, h: int, c: Color) -> void:
	for dy in h:
		for dx in w:
			_px(x + dx, y + dy, c)


func _disc(cx: float, cy: float, rx: float, ry: float, c: Color, noise := 0.0) -> void:
	for y in range(int(cy - ry), int(cy + ry) + 1):
		for x in range(int(cx - rx), int(cx + rx) + 1):
			var d := Vector2((x - cx) / rx, (y - cy) / ry).length()
			if d <= 1.0:
				var k := rng.randf_range(-noise, noise)
				_px(x, y, Color(c.r + k, c.g + k, c.b + k, c.a))


func _unit(team: int, type: int, frame: int) -> void:
	var coat := Defs.TEAM_COLORS[team]
	var dark := coat.darkened(0.4)
	var skin := Color(0.93, 0.75, 0.6)
	var black := Color(0.1, 0.08, 0.08)
	var steel := Color(0.8, 0.83, 0.88)
	var wood := Color(0.45, 0.28, 0.14)
	var white := Color(0.93, 0.92, 0.86)
	var name := "u%d_%d_%d" % [team, type, frame]
	if type == Defs.CANNON:
		_begin(name, 22, 18)
		_disc(10, 16, 9, 2, Color(0, 0, 0, 0.3))
		var recoil := 1 if frame == 2 else 0
		_r(5 - recoil, 8, 15, 4, Color(0.22, 0.22, 0.26))
		_r(5 - recoil, 8, 15, 1, Color(0.45, 0.45, 0.5))
		_r(19 - recoil, 7, 2, 6, black)
		_r(2, 12, 9, 2, wood)
		_disc(9, 13, 4.5, 4.5, wood)
		_disc(9, 13, 2.8, 2.8, wood.darkened(0.45))
		_disc(9, 13, 1.2, 1.2, steel)
		_r(9, 9 + frame % 2, 1, 2, coat)
		_r(3, 6, 4, 3, coat)
		return
	var mounted := Defs.mounted(type)
	var w := 24 if mounted else 16
	var h := 24 if mounted else 20
	_begin(name, w, h)
	_disc(w / 2.0 - 0.5, h - 2.0, 8.0 if mounted else 4.5, 1.8, Color(0, 0, 0, 0.3))
	var bx := 8
	var by := 3
	if mounted:
		var horse := Color(0.42, 0.26, 0.15) if team == 0 else Color(0.25, 0.18, 0.14)
		var leg := 1 if frame == 1 else 0
		_r(5 + leg, 17, 2, 5, horse.darkened(0.25))
		_r(9 - leg, 17, 2, 5, horse.darkened(0.25))
		_r(14 + leg, 17, 2, 5, horse.darkened(0.25))
		_r(17 - leg, 17, 2, 5, horse.darkened(0.25))
		_disc(11.5, 15, 8, 4, horse)
		_r(16, 9, 4, 6, horse)
		_r(17, 8, 5, 4, horse)
		_px(18, 7, horse)
		_px(20, 9, black)
		_r(3, 12, 2, 6, black)
		_r(9, 14, 5, 3, dark)
		bx = 9
		by = 2
	else:
		# 脚
		if frame == 1:
			_r(bx - 3, by + 11, 2, 4, black)
			_r(bx + 1, by + 11, 2, 3, black)
		else:
			_r(bx - 2, by + 11, 2, 4, black)
			_r(bx + 1, by + 11, 2, 4, black)
	# 胴と頭
	var body := coat
	if type == Defs.PEASANT:
		body = Color(0.62, 0.5, 0.33)
	elif type == Defs.OFFICER:
		body = white
	_r(bx - 3, by + 6, 6, 6, body)
	_r(bx - 3, by + 6, 2, 5, body.lightened(0.18))
	_r(bx + 2, by + 6, 1, 5, body.darkened(0.25))
	_r(bx - 3, by + 11, 6, 1, dark if type != Defs.PEASANT else coat)
	_r(bx - 2, by + 2, 4, 4, skin)
	_px(bx + 1, by + 3, black)
	var att := frame == 2
	match type:
		Defs.PEASANT:
			_r(bx - 4, by + 1, 8, 1, Color(0.85, 0.72, 0.35))
			_r(bx - 2, by - 1, 4, 2, Color(0.85, 0.72, 0.35))
			_r(bx - 3, by + 7, 1, 4, coat)
			if att:
				_r(bx + 3, by + 5, 4, 1, wood)
				_r(bx + 6, by + 4, 2, 4, steel)
			else:
				_r(bx + 4, by + 3, 1, 8, wood)
				_r(bx + 3, by + 2, 3, 2, steel)
		Defs.PIKE:
			_r(bx - 3, by, 6, 2, steel)
			_r(bx - 1, by - 1, 2, 1, steel)
			_r(bx - 2, by + 7, 4, 3, steel)
			if att:
				_r(bx - 4, by + 8, 11, 1, wood)
				_r(bx + 7, by + 8, 2, 1, steel)
			else:
				_r(bx + 4, by - 3, 1, 18, wood)
				_r(bx + 4, by - 3, 1, 3, steel)
		Defs.MUSKET:
			_r(bx - 4, by + 1, 8, 1, black)
			_r(bx - 2, by - 1, 4, 2, black)
			_px(bx, by - 2, coat.lightened(0.5))
			_r(bx - 3, by + 6, 1, 6, white)
			if att:
				_r(bx - 1, by + 6, 8, 1, wood)
				_r(bx + 4, by + 5, 4, 1, black)
			else:
				_r(bx + 3, by + 1, 1, 8, black)
				_r(bx + 2, by + 8, 2, 3, wood)
		Defs.CAVALRY:
			_r(bx - 3, by, 6, 2, steel)
			_r(bx - 1, by - 2, 1, 2, coat.lightened(0.3))
			_r(bx - 3, by + 6, 6, 3, steel.darkened(0.15))
			if att:
				_r(bx + 3, by + 7, 8, 1, steel)
			else:
				_r(bx + 4, by, 1, 8, steel)
		Defs.DRAGOON:
			_r(bx - 4, by + 1, 8, 1, black)
			_r(bx - 2, by - 1, 4, 2, coat.darkened(0.3))
			if att:
				_r(bx, by + 6, 10, 1, wood)
				_r(bx + 6, by + 5, 5, 1, black)
			else:
				_r(bx + 3, by + 1, 1, 7, black)
				_r(bx + 2, by + 7, 2, 3, wood)
		Defs.GRENADIER:
			_r(bx - 3, by - 3, 6, 5, black)
			_r(bx - 3, by + 1, 6, 1, Color(0.95, 0.8, 0.2))
			_px(bx, by - 4, Color(0.9, 0.3, 0.2))
			_r(bx - 4, by + 8, 3, 3, wood)
			if att:
				_r(bx + 2, by + 3, 4, 1, coat)
				_disc(bx + 7, by + 1, 1.8, 1.8, black)
				_px(bx + 8, by - 1, Color(1.0, 0.8, 0.2))
			else:
				_disc(bx + 4, by + 9, 1.8, 1.8, black)
				_px(bx + 4, by + 7, Color(1.0, 0.8, 0.2))
		Defs.OFFICER:
			_r(bx - 4, by + 1, 8, 1, black)
			_r(bx - 3, by - 1, 6, 2, black)
			_r(bx - 3, by - 3, 2, 2, coat)
			_r(bx - 2, by + 6, 1, 6, coat)
			_r(bx - 3, by + 6, 6, 1, Color(0.95, 0.8, 0.2))
			_r(bx + 4, by + 3 if not att else by + 7, 1 if not att else 5, 7 if not att else 1, steel)
		Defs.DRUMMER:
			_r(bx - 2, by - 1, 4, 3, black)
			_px(bx, by - 2, Color(0.95, 0.8, 0.2))
			_r(bx - 1, by + 9, 6, 5, white)
			_r(bx - 1, by + 9, 6, 1, coat)
			_r(bx - 1, by + 13, 6, 1, coat)
			_r(bx + 2, by + 7 if frame == 1 else by + 8, 4, 1, wood)


func _walls(x: int, y: int, w: int, h: int, c: Color) -> void:
	for dy in h:
		for dx in w:
			var course := dy / 4
			var joint := dy % 4 == 3 or (dx + course * 3) % 8 == 0
			var k := rng.randf_range(-0.035, 0.035) - (0.09 if joint else 0.0) - 0.1 * maxf(0.0, 1.0 - dy / 5.0)
			_px(x + dx, y + dy, Color(c.r + k, c.g + k, c.b + k))
	_r(x, y + h - 4, w, 4, Color(0.42, 0.4, 0.37))
	for dx in range(0, w, 6):
		_r(x + dx, y + h - 4, 1, 4, Color(0.3, 0.28, 0.26))
	_r(x, y, 2, h, c.lightened(0.1))
	_r(x + w - 3, y, 3, h, c.darkened(0.2))


func _roof(x: int, y: int, w: int, h: int, c: Color) -> void:
	for i in h:
		var inset := int((h - 1 - i) * 0.8)
		for dx in range(inset, w - inset):
			var shingle := i % 4 == 3 or (dx + (i / 4) * 3) % 6 == 0
			var shade := c.lightened(0.14 * (1.0 - float(dx) / w))
			if dx > w / 2:
				shade = c.darkened(0.14)
			_px(x + dx, y + i, shade.darkened(0.2) if shingle else shade)
		_px(x + inset, y + i, c.lightened(0.35))
		_px(x + w - inset - 1, y + i, c.darkened(0.4))
	_r(x + int((h - 1) * 0.8), y, w - int((h - 1) * 0.8) * 2, 1, c.lightened(0.4))
	_r(x, y + h - 1, w, 2, c.darkened(0.45))


func _window(x: int, y: int) -> void:
	_r(x - 2, y, 2, 5, Color(0.45, 0.3, 0.18))
	_r(x + 4, y, 2, 5, Color(0.45, 0.3, 0.18))
	_r(x - 1, y + 5, 6, 1, Color(0.85, 0.82, 0.74))
	_r(x, y, 4, 5, Color(0.25, 0.16, 0.1))
	_r(x + 1, y + 1, 2, 3, Color(0.95, 0.8, 0.4))


func _door(x: int, y: int, h: int) -> void:
	_r(x, y, 7, h, Color(0.22, 0.13, 0.07))
	_r(x + 1, y + 1, 5, h - 1, Color(0.38, 0.24, 0.12))


func _flag(x: int, y: int, team: int) -> void:
	_r(x, y, 1, 14, Color(0.3, 0.2, 0.1))
	_px(x, y - 1, Color(0.95, 0.8, 0.3))
	var name := "b%d_%d" % [team, _type]
	if not flags.has(name):
		flags[name] = []
	flags[name].append(Vector2(x + 1, y))


var _type := 0

func _building(team: int, type: int) -> void:
	_type = type
	var d: Dictionary = Defs.BUILDINGS[type]
	var w: int = d["w"] * 24
	var base: int = d["h"] * 24
	var h := base + 22
	_begin("b%d_%d" % [team, type], w, h)
	var plaster := Color(0.82, 0.74, 0.6)
	var brick := Color(0.66, 0.38, 0.28)
	var stone := Color(0.6, 0.6, 0.6)
	var timber := Color(0.55, 0.38, 0.22)
	var roof := Defs.TEAM_COLORS[team].darkened(0.1)
	_r(3, h - 5, w - 6, 5, Color(0, 0, 0, 0.25))
	if type == Defs.WALL:
		var rock := Color(0.62, 0.61, 0.58)
		_walls(0, 14, w, h - 14, rock)
		_r(0, 10, w, 5, rock.lightened(0.15))
		for i in 3:
			_r(i * 9, 4, 6, 7, rock)
			_r(i * 9, 4, 6, 1, rock.lightened(0.2))
		_r(8, 24, 1, 6, rock.darkened(0.3))
		_r(17, 33, 1, 6, rock.darkened(0.3))
		_r(9, h - 6, 6, 3, Defs.TEAM_COLORS[team])
		return
	match type:
		Defs.TOWN:
			_walls(5, 52, w - 10, h - 56, plaster)
			_roof(2, 26, w - 4, 28, roof)
			_walls(w / 2 - 12, 16, 24, 40, stone)
			_roof(w / 2 - 16, 2, 32, 18, roof.darkened(0.2))
			_disc(w / 2.0, 30, 6, 6, Color(0.95, 0.94, 0.85))
			_r(w / 2, 26, 1, 5, Color.BLACK)
			_door(w / 2 - 3, h - 22, 18)
			for i in [14, 28, 60, 74]:
				_window(i, 64)
				_window(i, 82)
			_flag(w / 2 + 17, 0, team)
		Defs.HOUSE:
			_walls(5, 36, w - 10, h - 40, plaster)
			_roof(2, 14, w - 4, 24, roof)
			_r(w - 14, 12, 5, 12, brick.darkened(0.2))
			_door(12, h - 18, 14)
			_window(27, 46)
		Defs.MILL:
			_walls(13, 30, w - 26, h - 34, stone)
			_roof(9, 14, w - 18, 18, timber)
			_door(w / 2 - 3, h - 18, 14)
			_window(w / 2 - 2, 46)
			_flag(w / 2, 2, team)
		Defs.DEPOT:
			_walls(4, 34, w - 8, h - 38, timber)
			_roof(1, 14, w - 2, 22, roof)
			_r(10, h - 24, 18, 20, Color(0.2, 0.12, 0.06))
			for i in 3:
				_r(36 + i * 9, h - 16, 8, 10, timber.lightened(0.2))
				_r(36 + i * 9, h - 12, 8, 1, Color(0.2, 0.2, 0.2))
		Defs.MINE:
			_disc(w / 2.0, h - 14, 21, 16, Color(0.45, 0.4, 0.36), 0.06)
			_r(14, h - 24, 20, 20, Color(0.07, 0.05, 0.04))
			_r(12, h - 27, 24, 4, timber)
			_r(12, h - 24, 3, 20, timber)
			_r(33, h - 24, 3, 20, timber)
			_roof(8, 16, 32, 12, roof)
		Defs.BARRACKS:
			_walls(4, 48, w - 8, h - 52, brick)
			_roof(1, 20, w - 2, 30, roof)
			_door(w / 2 - 8, h - 22, 18)
			_door(w / 2 + 1, h - 22, 18)
			for i in [12, 24, 68, 80]:
				_window(i, 60)
				_window(i, 76)
			_flag(12, 8, team)
			_flag(w - 22, 8, team)
		Defs.STABLE:
			_walls(4, 48, w - 8, h - 52, timber)
			_roof(1, 22, w - 2, 28, roof.darkened(0.15))
			for i in 4:
				_r(10 + i * 21, h - 26, 14, 22, Color(0.16, 0.1, 0.06))
				_r(10 + i * 21, h - 14, 14, 2, timber.lightened(0.15))
			_disc(16, h - 8, 8, 5, Color(0.85, 0.72, 0.3), 0.08)
			_flag(w / 2, 10, team)
		Defs.FOUNDRY:
			_walls(4, 44, w - 8, h - 48, brick.darkened(0.15))
			_roof(2, 24, w - 4, 22, roof.darkened(0.25))
			_r(w - 20, 6, 10, 30, brick.darkened(0.35))
			_disc(w - 15, 4, 6, 4, Color(0.6, 0.6, 0.6, 0.8))
			_r(12, h - 28, 26, 24, Color(0.1, 0.06, 0.04))
			_disc(25, h - 10, 8, 6, Color(0.95, 0.45, 0.1))
			_disc(52, h - 12, 8, 8, Color(0.2, 0.2, 0.22))
		Defs.MARKET:
			_walls(6, 40, w - 12, h - 44, timber)
			for i in 8:
				_r(2 + i * 8 + (1 if i > 3 else 0), 22, 8, 14, roof if i % 2 == 0 else plaster)
				_r(3 + i * 8, 36, 6, 3, roof if i % 2 == 0 else plaster)
			_r(12, h - 20, w - 24, 4, timber.lightened(0.25))
			for i in 4:
				_disc(17 + i * 13, h - 23, 4, 3, [Color(0.85, 0.72, 0.3), Color(0.7, 0.25, 0.2), Color(0.35, 0.55, 0.2), Color(0.6, 0.6, 0.62)][i], 0.05)
			_disc(w / 2.0, 12, 7, 7, Color(0.98, 0.8, 0.2))
			_disc(w / 2.0, 12, 4, 4, Color(0.8, 0.6, 0.1))
			_flag(w - 12, 6, team)
		Defs.SMITHY:
			_walls(4, 34, w - 8, h - 38, stone.darkened(0.1))
			_roof(1, 16, w - 2, 20, roof.darkened(0.2))
			_r(10, 6, 8, 20, brick.darkened(0.3))
			_door(30, h - 22, 18)
			_r(48, h - 14, 14, 4, Color(0.15, 0.15, 0.17))
			_r(52, h - 10, 6, 6, Color(0.15, 0.15, 0.17))
		Defs.TOWER:
			_walls(10, 24, w - 20, h - 28, stone)
			_r(6, 20, w - 12, 8, stone.lightened(0.1))
			for i in 4:
				_r(6 + i * 10, 14, 6, 7, stone)
			_window(w / 2 - 2, 36)
			_door(w / 2 - 3, h - 18, 14)
			_flag(w / 2, 0, team)


func _tree(i: int) -> void:
	_begin("tree%d" % i, 36, 48)
	_disc(20, 44, 13, 3.5, Color(0, 0, 0, 0.3))
	var trunk := Color(0.38, 0.24, 0.13)
	_r(16, 32, 5, 13, trunk)
	_r(16, 32, 2, 13, trunk.lightened(0.18))
	_r(14, 44, 9, 1, trunk)
	if i >= 4:
		# 針葉樹
		var g: Color = [Color(0.12, 0.31, 0.22), Color(0.17, 0.36, 0.2)][i - 4]
		for k in 4:
			var top := 2 + k * 8
			for row in 13:
				var half := int(1.5 + row * (0.55 + k * 0.17))
				for x in range(18 - half, 18 + half + 1):
					var c := g.lightened(0.16) if x < 18 - half / 3 else (g.darkened(0.25) if x > 18 + half / 3 else g)
					if row >= 11:
						c = c.darkened(0.25)
						if (x + k) % 3 == 0:
							continue
					var n := rng.randf_range(-0.05, 0.05)
					_px(x, top + row, Color(c.r + n, c.g + n, c.b + n))
		return
	# 広葉樹: 葉のかたまりを奥から重ねる(3番は紅葉)
	var base: Color = [Color(0.2, 0.42, 0.16), Color(0.28, 0.47, 0.15), Color(0.16, 0.37, 0.19), Color(0.68, 0.45, 0.13)][i]
	var clumps := [Vector2(18, 21), Vector2(9, 24), Vector2(27, 24), Vector2(11, 15), Vector2(26, 15), Vector2(18, 10), Vector2(17, 27), Vector2(19, 17)]
	for p: Vector2 in clumps:
		var at := p + Vector2(rng.randf_range(-2, 2), rng.randf_range(-2, 2))
		_disc(at.x + 1, at.y + 2, 8.5, 7.5, base.darkened(0.35), 0.04)
		_disc(at.x, at.y, 7.5, 6.5, base, 0.07)
		_disc(at.x - 2, at.y - 2.5, 4.5, 3.5, base.lightened(0.14), 0.08)
		for k in 6:
			_px(int(at.x - 5 + rng.randf() * 7), int(at.y - 5 + rng.randf() * 5), base.lightened(0.32))


func _stone(i: int) -> void:
	_begin("stone%d" % i, 30, 24)
	for k in 5:
		var x := 6.0 + rng.randf() * 18.0
		var y := 10.0 + rng.randf() * 9.0
		_disc(x, y, 6, 5, Color(0.55, 0.55, 0.58), 0.04)
		_disc(x - 2, y - 2, 3, 2, Color(0.75, 0.75, 0.78), 0.04)


func _ore(i: int) -> void:
	_begin("ore%d" % i, 32, 28)
	_disc(16, 23, 14, 4, Color(0, 0, 0, 0.28))
	for k in 5:
		var x := 8.0 + rng.randf() * 16.0
		var y := 12.0 + rng.randf() * 9.0
		_disc(x, y, 6, 5.5, Color(0.42, 0.33, 0.24), 0.05)
		_disc(x - 1.5, y - 2, 3.5, 2.5, Color(0.58, 0.47, 0.32), 0.04)
	# 金の粒ときらめき
	for k in 9:
		var x := 7 + rng.randi() % 18
		var y := 9 + rng.randi() % 13
		_r(x, y, 3, 2, Color(1.0, 0.78, 0.12))
		_px(x, y, Color(1.0, 0.96, 0.6))
	_r(12, 7, 1, 5, Color(1.0, 1.0, 0.85))
	_r(10, 9, 5, 1, Color(1.0, 1.0, 0.85))


func _rock(i: int) -> void:
	_begin("rock%d" % i, 30, 34)
	var peak := 4 + i * 3
	for y in range(peak, 32):
		var half := int((y - peak) * 0.62) + 1
		for x in range(15 - half, 15 + half):
			var c := Color(0.5, 0.46, 0.4) if x < 15 else Color(0.36, 0.33, 0.3)
			if y < peak + 5:
				c = Color(0.9, 0.92, 0.95) if x < 15 else Color(0.72, 0.75, 0.8)
			var k := rng.randf_range(-0.04, 0.04)
			_px(x, y, Color(c.r + k, c.g + k, c.b + k))


func _deposit_icon(res: int) -> void:
	_begin("dep%d" % res, 48, 40)
	var c: Color = Color(1.0, 0.82, 0.2) if res == Defs.GOLD else (Color(0.75, 0.45, 0.3) if res == Defs.IRON else Color(0.08, 0.08, 0.1))
	for k in 7:
		var x := 9.0 + rng.randf() * 30.0
		var y := 10.0 + rng.randf() * 22.0
		_disc(x, y, 7, 6, Color(0.45, 0.4, 0.35), 0.05)
		_disc(x - 1, y - 1, 3.5, 3, c, 0.06)


func _site() -> void:
	_begin("site", 48, 48)
	_r(2, 2, 44, 44, Color(0.55, 0.42, 0.26, 0.8))
	for i in 5:
		_r(2 + i * 10, 2, 3, 44, Color(0.42, 0.28, 0.14))
	_r(2, 12, 44, 3, Color(0.7, 0.55, 0.3))
	_r(2, 32, 44, 3, Color(0.7, 0.55, 0.3))


func _misc() -> void:
	for i in 3:
		_begin("smoke%d" % i, 14, 14)
		_disc(7, 7, 3.0 + i * 1.8, 3.0 + i * 1.8, Color(0.92, 0.9, 0.86, 0.75 - i * 0.2), 0.05)
	_begin("boom", 24, 24)
	_disc(12, 12, 11, 10, Color(0.95, 0.5, 0.1, 0.9), 0.08)
	_disc(12, 11, 6, 6, Color(1.0, 0.9, 0.4), 0.05)
	_begin("flash", 7, 5)
	_disc(3, 2, 3, 2, Color(1.0, 0.85, 0.3))
	_begin("ball", 5, 5)
	_disc(2, 2, 2.3, 2.3, Color(0.08, 0.08, 0.08))
	for team in Defs.MAX_TEAMS:
		_begin("corpse%d" % team, 16, 8)
		var coat := Defs.TEAM_COLORS[team].darkened(0.55)
		coat.a = 0.75
		_disc(8, 5, 5.5, 2.2, Color(0.22, 0.05, 0.03, 0.4), 0.03)
		_r(5, 4, 5, 2, coat)
		_r(3, 5, 2, 1, Color(0.08, 0.06, 0.05, 0.7))
		_px(10, 3, Color(0.55, 0.42, 0.33, 0.75))
		_px(10, 4, Color(0.55, 0.42, 0.33, 0.75))
	_begin("rubble", 48, 32)
	for k in 26:
		_disc(6 + rng.randf() * 36, 10 + rng.randf() * 16, 4, 3, Color(0.3, 0.27, 0.24), 0.1)


# ───────────── 地面 ─────────────
# 1マス=1ドットの「地図」を作り、細かい模様は ground.gdshader が描く

func build_ground(world: World) -> void:
	ground_img = Image.create_empty(World.N, World.N, false, Image.FORMAT_RGBA8)
	for y in World.N:
		for x in World.N:
			paint_tile(world, x, y)
	ground = ImageTexture.create_from_image(ground_img)


func paint_tile(world: World, x: int, y: int) -> void:
	ground_img.set_pixel(x, y, Color8(world.tiles[world.idx(x, y)], 0, 0))


func update_ground(world: World, x: int, y: int, w: int, h: int) -> void:
	for ty in range(maxi(0, y), mini(World.N, y + h)):
		for tx in range(maxi(0, x), mini(World.N, x + w)):
			paint_tile(world, tx, ty)
	ground.update(ground_img)


var _noise_tex: ImageTexture

func _noise_texture() -> ImageTexture:
	if _noise_tex != null:
		return _noise_tex
	var layers: Array[Image] = []
	for i in 3:
		var n := FastNoiseLite.new()
		n.seed = 100 + i
		n.frequency = [0.06, 0.025, 0.035][i]
		layers.append(n.get_seamless_image(256, 256))
	var out := Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
	for y in 256:
		for x in 256:
			out.set_pixel(x, y, Color(layers[0].get_pixel(x, y).r, layers[1].get_pixel(x, y).r, layers[2].get_pixel(x, y).r))
	_noise_tex = ImageTexture.create_from_image(out)
	return _noise_tex


func ground_node() -> ColorRect:
	var rect := ColorRect.new()
	rect.size = Vector2.ONE * World.SIZE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://ground.gdshader")
	mat.set_shader_parameter("tiles", ground)
	mat.set_shader_parameter("noise", _noise_texture())
	mat.set_shader_parameter("world_size", World.SIZE)
	rect.material = mat
	return rect


## ボタンなどに使う絵
func icon(name: String) -> AtlasTexture:
	var t := AtlasTexture.new()
	t.atlas = atlas
	t.region = rects[name]
	return t


## 不透明なドットの周りに濃い輪郭を付ける
func _outline(r: Rect2i) -> void:
	var edge := Color(0.09, 0.06, 0.05, 0.92)
	var marks: Array[Vector2i] = []
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if img.get_pixel(x, y).a > 0.9:
				continue
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var p := Vector2i(x, y) + d
				if r.has_point(p) and img.get_pixel(p.x, p.y).a > 0.9:
					marks.append(Vector2i(x, y))
					break
	for p in marks:
		img.set_pixel(p.x, p.y, edge)


func _sails(frame: int) -> void:
	_begin("sail%d" % frame, 44, 44)
	var c := Vector2(21.5, 21.5)
	for i in 4:
		var a := TAU * i / 4.0 + frame * TAU / 16.0 + 0.4
		var dir := Vector2.from_angle(a)
		var side := dir.orthogonal()
		for k in range(3, 21):
			var p := c + dir * k
			_px(int(p.x), int(p.y), Color(0.4, 0.26, 0.14))
			if k > 7:
				for j in range(1, 6):
					var q := p + side * j
					_r(int(q.x), int(q.y), 2, 1, Color(0.93, 0.9, 0.8) if k % 4 != 0 and j < 5 else Color(0.55, 0.4, 0.22))
	_disc(c.x, c.y, 2.5, 2.5, Color(0.25, 0.16, 0.1))


func _flags(team: int, frame: int) -> void:
	_begin("flag%d_%d" % [team, frame], 14, 10)
	for x in 12:
		var y := 1 + int(round(sin(x * 0.7 - frame * TAU / 4.0) * minf(1.0, x / 4.0)))
		var c := Defs.TEAM_COLORS[team]
		if sin(x * 0.7 - frame * TAU / 4.0) < -0.3:
			c = c.darkened(0.2)
		_r(x, y, 1, 7, c)
		_r(x, y + 3, 1, 1, Color(1.0, 0.92, 0.6))
