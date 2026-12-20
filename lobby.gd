extends CanvasLayer
## オンライン対戦の部屋づくりと参加の画面。マウスや指だけで全部操作できる。

const Net := preload("res://net.gd")
const NetWeb := preload("res://net_web.gd")
const Hud := preload("res://hud.gd")

var game  # main.gd
var net: Net = NetWeb.new() if OS.has_feature("web") else Net.new()

var _status: Label
var _code: LineEdit
var _columns: HBoxContainer
var _box: VBoxContainer
var _players: Label
var _start: Button
var _fill: CheckButton
var _open: CheckButton
var _mode := 0
var _started := false


func _ready() -> void:
	net.tag = str(game.NET_VERSION)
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
	_box = VBoxContainer.new()
	_box.custom_minimum_size = Vector2(560, 0)
	_box.add_theme_constant_override("separation", 8)
	panel.add_child(_box)
	var title := _label(_box, "オンライン対戦 (2〜4人)")
	title.add_theme_font_size_override("font_size", 28)

	_columns = HBoxContainer.new()
	_columns.add_theme_constant_override("separation", 24)
	_box.add_child(_columns)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(330, 0)
	left.add_theme_constant_override("separation", 10)
	_columns.add_child(left)
	_label(left, "― 部屋を作る ―")
	_button(left, "国づくり対戦の部屋を作る", _host.bind(0))
	_button(left, "大会戦の部屋を作る", _host.bind(1))
	var note := _label(left, "平和時間と初期資源は、部屋を作る人のメニューの設定になります。\n打ち合わせには公開サーバー(%s と Google の STUN)を使います。\n対戦相手には、あなたのIPアドレスが伝わります。知っている人と遊んでください。" % ("broker.emqx.io" if OS.has_feature("web") else "ntfy.sh"))
	note.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	note.add_theme_font_size_override("font_size", 13)

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 6)
	_columns.add_child(right)
	_button(right, "コードなしで参加 (空いている部屋に入る)", _find)
	_label(right, "― または部屋コードを押して入れる ―")
	_code = LineEdit.new()
	_code.placeholder_text = "部屋コード"
	_code.max_length = 11
	_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code.add_theme_font_size_override("font_size", 24)
	_code.text_submitted.connect(func(_t: String) -> void: _join())
	# スマホではキーボードを出さず、下の文字ボタンで入れる
	_code.virtual_keyboard_enabled = false
	right.add_child(_code)
	var keys := GridContainer.new()
	keys.columns = 8
	right.add_child(keys)
	for c in Net.LETTERS:
		var b := _button(keys, c, _type.bind(c))
		b.custom_minimum_size = Vector2(48, 40)
	var row := HBoxContainer.new()
	right.add_child(row)
	for item: Array in [["1文字消す", _erase], ["全部消す", _show_code.bind("")], ["貼り付け", _paste], ["参加する", _join]]:
		_button(row, item[0], item[1]).size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_status = _label(_box, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_button(_box, "戻る", game.show_menu)


func _label(box: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(l)
	return l


func _button(box: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 46)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	box.add_child(b)
	return b


## 10文字を5文字ずつに区切って出す
func _show_code(text: String) -> void:
	var clean := Net.clean_code(text).left(10)
	_code.text = clean.left(5) + ("-" + clean.substr(5) if clean.length() > 5 else "")


func _type(c: String) -> void:
	_show_code(Net.clean_code(_code.text) + c)


func _erase() -> void:
	var clean := Net.clean_code(_code.text)
	_show_code(clean.left(maxi(0, clean.length() - 1)))


## ブラウザはページから勝手に貼り付けを読めないので、入力欄を出してもらう
func _paste() -> void:
	var text := ""
	if OS.has_feature("web"):
		var got: Variant = JavaScriptBridge.eval("window.prompt('部屋コードを貼り付けて OK を押してください', '')", true)
		text = got if got is String else ""
	else:
		text = DisplayServer.clipboard_get()
	if Net.clean_code(text) != "":
		_show_code(text)


func _copy(code: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.prompt('この部屋コードをコピーして、相手に送ってください', '%s')" % code, true)
	else:
		DisplayServer.clipboard_set(code)
		_status.text = "コピーしました"


func _host(mode: int) -> void:
	_mode = mode
	var code := Net.new_code()
	net.host(code)
	_columns.visible = false
	var view := VBoxContainer.new()
	view.add_theme_constant_override("separation", 10)
	_box.add_child(view)
	_box.move_child(view, _status.get_index())
	_label(view, "この部屋コードを相手に伝えてください")
	_label(view, code).add_theme_font_size_override("font_size", 48)
	_button(view, "コードをコピー", _copy.bind(code))
	_players = _label(view, "")
	_open = CheckButton.new()
	_open.text = "コードなしで誰でも入れる (知らない人にもIPアドレスが伝わります)"
	_open.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_open.focus_mode = Control.FOCUS_NONE
	_open.button_pressed = true
	_open.toggled.connect(func(on: bool) -> void: net.open = on)
	net.open = true
	view.add_child(_open)
	_fill = CheckButton.new()
	_fill.text = "足りない国はコンピューターにして、4国で戦う"
	_fill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_fill.focus_mode = Control.FOCUS_NONE
	view.add_child(_fill)
	_start = _button(view, "この人数で始める", _start_game)
	_start.disabled = true
	_label(view, "ブラウザ版はブラウザ版(スマホ・PC)どうし、Windows版はWindows版どうしで遊べます")


func _find() -> void:
	net.find()
	_columns.visible = false


func _join() -> void:
	if Net.clean_code(_code.text).length() != 10:
		_status.text = "部屋コードは10文字です"
		return
	net.join(_code.text)
	_columns.visible = false


func _start_game() -> void:
	var guests := net.guest_count()
	if guests < 1 or _started:
		return
	var config := {"version": game.NET_VERSION, "mode": _mode, "seed": randi(), "players": guests + 1,
		"teams": 4 if _fill.button_pressed else guests + 1, "level": game.difficulty(),
		"peace": game.peace_seconds(), "res": game.start_resources()}
	net.lock()
	for slot in range(1, guests + 1):
		var theirs := config.duplicate()
		theirs["you"] = slot
		net.send_to(slot, ["start", theirs])
	config["you"] = 0
	_begin(config)


func _process(delta: float) -> void:
	if net == null or _started:
		return
	net.poll(delta)
	if net.state != "idle":
		_status.text = net.status
	if net.is_host:
		if _players != null:
			var n := net.guest_count()
			_players.text = "いま %d 人 (あなたを含む) / 4人まで" % (n + 1)
			_start.disabled = n < 1
		return
	if net.state != "connected":
		return
	_status.text = "つながりました。部屋を作った人が始めるのを待っています…"
	while not net.inbox.is_empty():
		var m: Array = net.inbox.pop_front()[1]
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
