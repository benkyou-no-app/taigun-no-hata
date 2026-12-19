extends Node2D
## メニューの背景: 草原を行進する両軍

const Art := preload("res://art.gd")
const World := preload("res://world.gd")

var art: Art
var _t := 0.0
var _floor: ColorRect
var _world: World


func setup(a: Art) -> void:
	art = a
	var w := World.new()
	w.generate(11)
	_world = w
	art.build_ground(w)
	_floor = art.ground_node()
	_floor.show_behind_parent = true
	_floor.position = Vector2(-1500, -2900)
	add_child(_floor)


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()


func _sprite(name: String, foot: Vector2, flip: bool) -> void:
	var r: Rect2i = art.rects[name]
	var size := Vector2(r.size) * Art.TEXEL
	var dst := Rect2(foot - Vector2(size.x * 0.5, size.y), size)
	if flip:
		dst.size.x = -size.x
	draw_texture_rect_region(art.atlas, dst, Rect2(r))


func _draw() -> void:
	var view := get_viewport_rect().size
	var anim := int(_t * 5.0)
	# 背景の森と岩山
	var first := Vector2i((-_floor.position / World.TS).floor())
	for y in range(first.y, mini(World.N, first.y + int(view.y / World.TS) + 3)):
		for x in range(first.x, mini(World.N, first.x + int(view.x / World.TS) + 2)):
			var t := _world.tiles[_world.idx(x, y)]
			if t != World.TREE and t != World.ROCK:
				continue
			var mix := absi((x * 73856093) ^ (y * 19349663))
			var foot := Vector2((x + 0.5) * World.TS + mix % 17 - 8, (y + 0.9) * World.TS) + _floor.position
			_sprite(("tree%d" % [0, 1, 2, 4, 5][mix % 5]) if t == World.TREE else "rock%d" % (mix % 3), foot, mix % 2 == 0)
	for side in 2:
		# 左右の端を、それぞれの軍が下から上へ行進する
		var x0 := 70.0 if side == 0 else view.x - 250.0
		var rows := int(view.y / 58.0) + 3
		for i in rows:
			var y := fposmod(i * 58.0 - _t * 26.0, rows * 58.0) - 40.0
			for k in 5:
				var type := 6 if (i % 7 == 0 and k == 2) else (5 if (i % 7 == 0 and k == 1) else (1 if (i / 7) % 2 == 0 else 2))
				_sprite("u%d_%d_%d" % [side, type, (anim + i + k) % 2], Vector2(x0 + k * 45.0, y), side == 1)
