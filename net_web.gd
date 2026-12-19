extends "res://net.gd"
## ブラウザ版の通信。流れはPC版と同じで、使う部品だけがブラウザで使えるもの。
## 1. 打ち合わせ: 無料の公開MQTTサーバー(WebSocket)で、部屋コードで暗号化した接続先を交換する
## 2. 直接接続: WebRTC でブラウザどうしをつなぐ。ゲームの通信は公開サーバーを通らない

const BROKER := "wss://broker.emqx.io:8084/mqtt"
const ICE := {"iceServers": [{"urls": ["stun:stun.l.google.com:19302"]}]}
const GATHER := 2.5     # 接続先の候補を集めてから、まとめて1通で送る
const CHUNK := 16000    # 大きいデータは分けて送る
const TIMEOUT := 40.0

var _ws: WebSocketPeer
var _ws_ready := false
var _subscribed := false
var _pc: WebRTCPeerConnection
var _ch: WebRTCDataChannel
var _local := {}        # 自分の接続情報 {sdp, ice}
var _gather := -1.0
var _resend := 0.0
var _ping := 0.0
var _lost := 0.0
var _answered := false
var _rx := PackedByteArray()
var _buf := PackedByteArray()


func host(code: String) -> void:
	_setup(code, true)
	_open_broker()
	state = "signaling"
	status = "相手が参加するのを待っています…"


func join(code: String) -> void:
	_setup(code, false)
	_guest_id = Crypto.new().generate_random_bytes(8).hex_encode()
	_open_broker()
	_make_peer()
	if _pc != null:
		_pc.create_offer()
	state = "signaling"
	status = "部屋を作った人の返事を待っています…"


func close() -> void:
	if _ch != null:
		_ch.close()
	if _pc != null:
		_pc.close()
	_ch = null
	_pc = null
	_close_broker()
	_local = {}
	_gather = -1.0
	_answered = false
	_lost = 0.0
	_rx.clear()
	super()


func send(msg: Array) -> void:
	if state != "connected":
		return
	var data := var_to_bytes(msg)
	var at := 0
	while at < data.size():
		var part := PackedByteArray([1 if at + CHUNK < data.size() else 0])
		part.append_array(data.slice(at, at + CHUNK))
		_ch.put_packet(part)
		at += CHUNK


func poll(delta: float) -> void:
	if state == "idle" or state == "failed" or state == "closed":
		return
	if _pc != null:
		_pc.poll()
	if state == "connected":
		_receive(delta)
		return
	_elapsed += delta
	_broker_step(delta)
	if state == "failed":
		return
	if _gather >= 0.0:
		_gather -= delta
		if _gather < 0.0:
			_send_local()
	# 届かなかったときのために、参加する側は返事が来るまで送り直す
	if not is_host and not _answered and not _local.is_empty() and _gather < 0.0:
		_resend -= delta
		if _resend <= 0.0:
			_send_local()
	if _ch != null and _ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		state = "connected"
		status = "つながりました！"
		_close_broker()
	elif _answered and _elapsed > TIMEOUT:
		_fail("直接つながりませんでした。どちらかの回線(ルーター)が直接通信を通さないようです")
	elif not is_host and not _answered and _elapsed > TIMEOUT:
		_fail("部屋が見つかりません。コードと、相手が待っているかを確認してください")


func _receive(delta: float) -> void:
	while _ch.get_available_packet_count() > 0:
		var part := _ch.get_packet()
		if part.is_empty():
			continue
		_rx.append_array(part.slice(1))
		if part[0] == 0:
			var msg: Variant = bytes_to_var(_rx)
			_rx.clear()
			if msg is Array and not msg.is_empty():
				inbox.append(msg)
	var s := _pc.get_connection_state()
	_lost = _lost + delta if s == WebRTCPeerConnection.STATE_DISCONNECTED else 0.0
	if _ch.get_ready_state() == WebRTCDataChannel.STATE_CLOSED or s == WebRTCPeerConnection.STATE_FAILED \
			or s == WebRTCPeerConnection.STATE_CLOSED or _lost > 15.0:
		state = "closed"
		status = "相手との接続が切れました"


# ───────────── 直接接続(WebRTC) ─────────────

func _make_peer() -> void:
	_pc = WebRTCPeerConnection.new()
	if _pc.initialize(ICE) != OK:
		_fail("このブラウザは直接通信に対応していません")
		return
	_ch = _pc.create_data_channel("game", {"negotiated": true, "id": 1})
	_local = {"ice": []}
	var pc := _pc
	var local := _local
	pc.session_description_created.connect(func(type: String, sdp: String) -> void:
		local["type"] = type
		local["sdp"] = sdp
		pc.set_local_description(type, sdp)
		_gather = GATHER)
	pc.ice_candidate_created.connect(func(media: String, index: int, candidate: String) -> void:
		local["ice"].append([media, index, candidate]))


func _send_local() -> void:
	if not _local.has("sdp") or not _subscribed:
		_gather = 0.3
		return
	_resend = 4.0
	var data := {"id": _guest_id, "type": _local["type"], "sdp": _local["sdp"], "ice": _local["ice"].slice(0, 30)}
	_mqtt_publish("g" if is_host else "h", seal(data))


func _signal_received(data: Dictionary) -> void:
	if not (data.get("sdp") is String and data.get("ice") is Array and data.get("id") is String):
		return
	if is_host and data.get("type") == "offer":
		if _guest_id == "":
			_guest_id = data["id"]
			_make_peer()
			if _pc == null or not _apply_remote(data):
				return
			_answered = true
			_elapsed = 0.0
			status = "相手と直接つないでいます…"
		elif _guest_id == data["id"] and _local.has("sdp") and _gather < 0.0:
			_send_local()  # 返事が届いていないようなので、もう一度
	elif not is_host and data.get("type") == "answer" and data["id"] == _guest_id and not _answered:
		if _apply_remote(data):
			_answered = true
			_elapsed = 0.0
			status = "相手と直接つないでいます…"


func _apply_remote(data: Dictionary) -> bool:
	if _pc.set_remote_description(str(data["type"]), data["sdp"]) != OK:
		return false
	for c: Variant in (data["ice"] as Array).slice(0, 40):
		if c is Array and c.size() == 3:
			_pc.add_ice_candidate(str(c[0]), int(c[1]), str(c[2]))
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
			sub.append_array(_field(_path("h" if is_host else "g")))
			sub.append(0)
			_mqtt_send(0x82, sub)
		elif kind == 9:  # SUBACK
			_subscribed = true
		elif kind == 3 and body.size() >= 2:
			var start := 2 + (body[0] << 8 | body[1])
			if start <= body.size():
				_signal_received(unseal(body.slice(start).get_string_from_utf8()))
