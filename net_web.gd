extends "res://net.gd"
## ブラウザ版の通信。流れはPC版と同じで、使う部品だけがブラウザで使えるもの。
## 1. 打ち合わせ: 無料の公開MQTTサーバー(WebSocket)で、部屋コードで暗号化した接続先を交換する
## 2. 直接接続: WebRTC でブラウザどうしをつなぐ。ゲームの通信は公開サーバーを通らない

const BROKER := "wss://broker.emqx.io:8084/mqtt"
const ICE := {"iceServers": [{"urls": ["stun:stun.l.google.com:19302"]}]}
const GATHER := 2.5     # 接続先の候補を集めてから、まとめて1通で送る
const CHUNK := 16000    # 大きいデータは分けて送る
const TIMEOUT := 40.0
const OPEN_PATH := "taigun-nohata/open"

var _ws: WebSocketPeer
var _ws_ready := false
var _subscribed := false
var _links: Array = []   # 直接の道。参加者は1本、部屋を作った人は人数分
var _guests: Array = []  # ホスト: 開通した道(番号-1の順。抜けたら null)
var _ping := 0.0
var _buf := PackedByteArray()


func find() -> void:
	close()
	is_host = false
	searching = true
	_open_broker()
	state = "signaling"
	status = "空いている部屋をさがしています…"


## ブラウザ版の掲示板は過去の分が残らないので、こまめに掲示し直す
func _open_step(delta: float) -> void:
	super(minf(delta, 1.0) * (OPEN_EVERY / 3.0))


func _announce(text: String) -> bool:
	if _ws == null or not _subscribed:
		return false
	var body := _field(OPEN_PATH)
	body.append_array(text.to_utf8_buffer())
	_mqtt_send(0x30, body)
	return true


func host(code: String) -> void:
	_setup(code, true)
	_open_broker()
	state = "signaling"
	status = "相手が参加するのを待っています…"


func join(code: String) -> void:
	_setup(code, false)
	_guest_id = Crypto.new().generate_random_bytes(8).hex_encode()
	_open_broker()
	var link := _make_link(_guest_id)
	if not link.is_empty():
		link["pc"].create_offer()
	state = "signaling"
	status = "部屋を作った人の返事を待っています…"


func close() -> void:
	for link: Dictionary in _links:
		link["ch"].close()
		link["pc"].close()
	_links.clear()
	_guests.clear()
	_close_broker()
	super()


func guest_count() -> int:
	return _guests.filter(func(l: Variant) -> bool: return l != null).size()


func lock() -> void:
	locked = true
	state = "connected"
	_close_broker()
	for link: Dictionary in _links.duplicate():
		if not _guests.has(link):
			_drop(link)


func send(msg: Array) -> void:
	if state != "connected":
		return
	if is_host:
		relay(msg, 0)
	elif not _links.is_empty():
		_put_link(_links[0], msg)


func send_to(slot: int, msg: Array) -> void:
	if slot >= 1 and slot <= _guests.size() and _guests[slot - 1] != null:
		_put_link(_guests[slot - 1], msg)


func relay(msg: Array, except: int) -> void:
	for i in _guests.size():
		if _guests[i] != null and i + 1 != except:
			_put_link(_guests[i], msg)


func _put_link(link: Dictionary, msg: Array) -> void:
	var ch: WebRTCDataChannel = link["ch"]
	if ch.get_ready_state() != WebRTCDataChannel.STATE_OPEN:
		return
	var data := var_to_bytes(msg)
	var at := 0
	while at < data.size():
		var part := PackedByteArray([1 if at + CHUNK < data.size() else 0])
		part.append_array(data.slice(at, at + CHUNK))
		ch.put_packet(part)
		at += CHUNK


func poll(delta: float) -> void:
	if state == "idle" or state == "failed" or state == "closed":
		return
	if _ws != null:
		_broker_step(delta)
		if state == "failed":
			return
	_elapsed += delta
	_open_step(delta)
	if searching:
		if _elapsed > 12.0:
			_fail("空いている部屋がありません。部屋を作るか、少し待ってもう一度押してください")
		return
	for link: Dictionary in _links.duplicate():
		_link_step(link, delta)
		if state == "failed" or state == "closed" or state == "idle":
			return
	if not is_host and state != "connected" and _elapsed > TIMEOUT:
		var answered: bool = not _links.is_empty() and _links[0]["answered"]
		_fail("直接つながりませんでした。どちらかの回線(ルーター)が直接通信を通さないようです" if answered else "部屋が見つかりません。コードと、相手が待っているかを確認してください")


func _link_step(link: Dictionary, delta: float) -> void:
	var pc: WebRTCPeerConnection = link["pc"]
	var ch: WebRTCDataChannel = link["ch"]
	pc.poll()
	if link["open"]:
		while ch.get_available_packet_count() > 0:
			var part := ch.get_packet()
			if part.is_empty():
				continue
			var rx: PackedByteArray = link["rx"]
			rx.append_array(part.slice(1))
			link["rx"] = rx
			if part[0] == 0:
				var msg: Variant = bytes_to_var(rx)
				link["rx"] = PackedByteArray()
				if msg is Array and not msg.is_empty():
					inbox.append([_guests.find(link) + 1 if is_host else 0, msg])
		var s := pc.get_connection_state()
		link["lost"] = link["lost"] + delta if s == WebRTCPeerConnection.STATE_DISCONNECTED else 0.0
		if ch.get_ready_state() == WebRTCDataChannel.STATE_CLOSED or s == WebRTCPeerConnection.STATE_FAILED \
				or s == WebRTCPeerConnection.STATE_CLOSED or link["lost"] > 15.0:
			_link_lost(link)
		return
	link["age"] += delta
	if link["gather"] >= 0.0:
		link["gather"] -= delta
		if link["gather"] < 0.0:
			_send_local(link)
	# 届かなかったときのために、参加する側は返事が来るまで送り直す
	if not is_host and not link["answered"] and link.has("sdp") and link["gather"] < 0.0:
		link["resend"] -= delta
		if link["resend"] <= 0.0:
			_send_local(link)
	if ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		link["open"] = true
		if is_host:
			if _guests.size() < MAX_GUESTS and not locked:
				_guests.append(link)
			else:
				_drop(link)
		else:
			state = "connected"
			status = "つながりました！"
			_close_broker()
	elif is_host and link["age"] > TIMEOUT:
		_drop(link)


func _drop(link: Dictionary) -> void:
	link["ch"].close()
	link["pc"].close()
	_links.erase(link)


func _link_lost(link: Dictionary) -> void:
	_drop(link)
	if not is_host:
		state = "closed"
		status = "部屋を作った人との接続が切れました"
	elif not locked:
		_guests.erase(link)
	else:
		var i := _guests.find(link)
		if i >= 0:
			_guests[i] = null
			gone.append(i + 1)
		if guest_count() == 0:
			state = "closed"
			status = "全員との接続が切れました"


# ───────────── 直接接続(WebRTC) ─────────────

func _make_link(id: String) -> Dictionary:
	var pc := WebRTCPeerConnection.new()
	if pc.initialize(ICE) != OK:
		_fail("このブラウザは直接通信に対応していません")
		return {}
	var link := {"id": id, "pc": pc, "ch": pc.create_data_channel("game", {"negotiated": true, "id": 1}), "ice": [],
		"gather": -1.0, "resend": 0.0, "answered": false, "open": false, "lost": 0.0, "age": 0.0, "rx": PackedByteArray()}
	pc.session_description_created.connect(func(type: String, sdp: String) -> void:
		link["type"] = type
		link["sdp"] = sdp
		pc.set_local_description(type, sdp)
		link["gather"] = GATHER)
	pc.ice_candidate_created.connect(func(media: String, index: int, candidate: String) -> void:
		link["ice"].append([media, index, candidate]))
	_links.append(link)
	return link


func _send_local(link: Dictionary) -> void:
	if not link.has("sdp") or not _subscribed:
		link["gather"] = 0.3
		return
	link["resend"] = 4.0
	var data := {"id": link["id"], "type": link["type"], "sdp": link["sdp"], "ice": link["ice"].slice(0, 30)}
	_mqtt_publish("g" if is_host else "h", seal(data))


func _signal_received(data: Dictionary) -> void:
	if not (data.get("sdp") is String and data.get("ice") is Array and data.get("id") is String):
		return
	var known: Array = _links.filter(func(l: Dictionary) -> bool: return l["id"] == data["id"])
	if is_host and data.get("type") == "offer" and not locked:
		if known.is_empty():
			if _links.size() >= MAX_GUESTS:
				return
			var link := _make_link(data["id"])
			if not link.is_empty() and _apply_remote(link, data):
				link["answered"] = true
		elif not known[0]["open"] and known[0].has("sdp") and known[0]["gather"] < 0.0:
			_send_local(known[0])  # 返事が届いていないようなので、もう一度
	elif not is_host and data.get("type") == "answer" and not known.is_empty() and not known[0]["answered"]:
		if _apply_remote(known[0], data):
			known[0]["answered"] = true
			_elapsed = 0.0
			status = "相手と直接つないでいます…"


func _apply_remote(link: Dictionary, data: Dictionary) -> bool:
	var pc: WebRTCPeerConnection = link["pc"]
	if pc.set_remote_description(str(data["type"]), data["sdp"]) != OK:
		return false
	for c: Variant in (data["ice"] as Array).slice(0, 40):
		if c is Array and c.size() == 3:
			pc.add_ice_candidate(str(c[0]), int(c[1]), str(c[2]))
	return true


# ───────────── 打ち合わせ(MQTT) ─────────────

func _open_broker() -> void:
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_ws.inbound_buffer_size = 1 << 19
	_ws.outbound_buffer_size = 1 << 19
	_ws_ready = false
	_subscribed = false
	_buf.clear()
	if _ws.connect_to_url(BROKER) != OK:
		_fail("打ち合わせ用サーバーにつながりません。ネット接続を確認してください")


func _close_broker() -> void:
	if _ws != null:
		_ws.close()
		_ws.poll()
	_ws = null
	_ws_ready = false
	_subscribed = false


static func _field(s: String) -> PackedByteArray:
	var b := s.to_utf8_buffer()
	return PackedByteArray([b.size() >> 8, b.size() & 255]) + b


func _mqtt_send(type: int, body: PackedByteArray) -> void:
	var out := PackedByteArray([type])
	var n := body.size()
	while true:
		var digit := n % 128
		n /= 128
		out.append(digit | (128 if n > 0 else 0))
		if n == 0:
			break
	out.append_array(body)
	_ws.send(out, WebSocketPeer.WRITE_MODE_BINARY)


func _path(side: String) -> String:
	return "taigun-nohata/%s/%s" % [_topic, side]


func _mqtt_publish(side: String, text: String) -> void:
	var body := _field(_path(side))
	body.append_array(text.to_utf8_buffer())
	_mqtt_send(0x30, body)


func _broker_step(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_CLOSED:
		_fail("打ち合わせ用サーバーにつながりません。ネット接続を確認してください")
		return
	if st != WebSocketPeer.STATE_OPEN:
		return
	if not _ws_ready:
		_ws_ready = true
		var hello := _field("MQTT")
		hello.append_array(PackedByteArray([4, 2, 0, 60]))  # 3.1.1 / 新しい接続 / 60秒
		hello.append_array(_field("tg-" + Crypto.new().generate_random_bytes(8).hex_encode()))
		_mqtt_send(0x10, hello)
	while _ws != null and _ws.get_available_packet_count() > 0:
		_buf.append_array(_ws.get_packet())
		_read_packets()
	_ping += delta
	if _ws != null and _ping > 20.0:
		_ping = 0.0
		_mqtt_send(0xC0, PackedByteArray())


func _read_packets() -> void:
	while _ws != null and _buf.size() >= 2:
		var n := 0
		var mul := 1
		var i := 1
		while true:
			if i >= _buf.size() or i > 4:
				return
			n += (_buf[i] & 127) * mul
			mul *= 128
			i += 1
			if _buf[i - 1] < 128:
				break
		if i + n > _buf.size():
			return
		var kind := _buf[0] >> 4
		var body := _buf.slice(i, i + n)
		_buf = _buf.slice(i + n)
		if kind == 2:  # CONNACK: 自分あての話題を受け取る
			var sub := PackedByteArray([0, 1])
			sub.append_array(_field(OPEN_PATH if searching else _path("h" if is_host else "g")))
			sub.append(0)
			_mqtt_send(0x82, sub)
		elif kind == 9:  # SUBACK
			_subscribed = true
		elif kind == 3 and body.size() >= 2:
			var start := 2 + (body[0] << 8 | body[1])
			if start <= body.size():
				_message(body.slice(start).get_string_from_utf8())
