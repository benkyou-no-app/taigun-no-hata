extends CanvasLayer
## オンライン対戦の部屋づくりと参加の画面

const Net := preload("res://net.gd")
const NetWeb := preload("res://net_web.gd")
const Hud := preload("res://hud.gd")

var game  # main.gd
var net: Net = NetWeb.new() if OS.has_feature("web") else Net.new()

var _status: Label
var _code: LineEdit
var _choices: VBoxContainer
var _mode := 0
var _started := false


func _ready() -> void:
	var bg: Node2D = load("res://menu_bg.gd").new()
	bg.setup(game.art)
	add_child(bg)
	var root := Control.new()
	root.theme = Hud.make_theme()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(560, 0)
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var title := _label(box, "オンライン対戦 (2人)")
	title.add_theme_font_size_override("font_size", 32)
	_choices = VBoxContainer.new()
	_choices.add_theme_constant_override("separation", 10)
	box.add_child(_choices)
	_button(_choices, "部屋を作る: 国づくり対戦", _host.bind(0))
	_button(_choices, "部屋を作る: 大会戦 (1200人)", _host.bind(1))
	_label(_choices, "― 相手の部屋に参加する ―")
	_code = LineEdit.new()
	_code.placeholder_text = "部屋コードを入力"
	_code.max_length = 20
	_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code.text_submitted.connect(func(_t: String) -> void: _join())
	_choices.add_child(_code)
	_button(_choices, "参加する", _join)
	_status = _label(box, "国づくり対戦の平和時間と初期資源は、部屋を作る人のメニューの設定になります。\n打ち合わせには公開サーバー(%s と Google の STUN)を使います。\n対戦相手には、あなたのIPアドレスが伝わります。知っている人と遊んでください。" % ("broker.emqx.io" if OS.has_feature("web") else "ntfy.sh"))
	_status.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_button(box, "戻る", game.show_menu)


func _label(box: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(l)
	return l


func _button(box: Node, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 40)
	b.pressed.connect(action)
	box.add_child(b)


func _host(mode: int) -> void:
	_mode = mode
	var code := Net.new_code()
	net.host(code)
	_choices.visible = false
	var web := OS.has_feature("web")
	if not web:
		DisplayServer.clipboard_set(code)  # ブラウザでは自動コピーが許されないことがある
	var box := _status.get_parent()
	var shown := LineEdit.new()
	shown.text = code
	shown.editable = false
	shown.alignment = HORIZONTAL_ALIGNMENT_CENTER
	shown.add_theme_font_size_override("font_size", 40)
	box.add_child(shown)
	box.move_child(shown, _status.get_index())
	var hint := _label(box, "このコードを相手に伝えてください%s\nブラウザ版はブラウザ版どうし、PC版はPC版どうしで遊べます" % ("" if web else "(コピー済み)"))
	box.move_child(hint, _status.get_index())


func _join() -> void:
	if Net.clean_code(_code.text).length() != 10:
		_status.text = "部屋コードは10文字です"
		return
	net.join(_code.text)
	_choices.visible = false


func _process(delta: float) -> void:
	if net == null or _started:
		return
	net.poll(delta)
	if net.state != "idle":
		_status.text = net.status
	if net.state != "connected":
		return
	if net.is_host:
		var config := {"version": game.NET_VERSION, "mode": _mode, "seed": randi(),
			"peace": game.peace_seconds(), "res": game.start_resources()}
		net.send(["start", config])
		_begin(config)
	else:
		while not net.inbox.is_empty():
			var m: Array = net.inbox.pop_front()
			if m.size() == 2 and m[0] is String and m[0] == "start" and m[1] is Dictionary:
				if m[1].get("version") != game.NET_VERSION:
					net.close()
					_status.text = "相手とゲームの版が違います。同じ版で遊んでください"
					_started = true
				else:
					_begin(m[1])
				return


func _begin(config: Dictionary) -> void:
	_started = true
	var n := net
	net = null
	game.start_online.call_deferred(config, n)


func _exit_tree() -> void:
	if net != null:
		net.close()
