extends RefCounted
## 2人をつなぐ。
## 1. 打ち合わせ: 無料の公開サーバー(ntfy.sh)で、部屋コードで暗号化した接続先を交換する
## 2. 直接接続: 両方から同時にパケットを送ってルーターに穴を開け(UDPホールパンチ)、ENetでつなぐ
## 打ち合わせの後のゲームの通信は、公開サーバーを通らない。

const SIGNAL_HOST := "ntfy.sh"
const STUN_HOST := "stun.l.google.com"   # 自分の外から見た住所を教えてくれる公開サーバー
const STUN_PORT := 19302
const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const PUNCH_TIMEOUT := 25.0

var state := "idle"   # idle / stun / signaling / punching / connected / closed / failed
var status := ""
var is_host := false
var inbox: Array = [] # 相手から届いたゲームのデータ
var public_found := false

var _topic := ""
var _key := PackedByteArray()
var _udp: PacketPeerUDP
var _txid := PackedByteArray()
var _stun_ip := ""
var _stun_t := 0.0
var _stun_tries := 0
var _local_port := 0
var _my_addrs: Array = []
var _their_addrs: Array = []
var _conn: ENetConnection
var _peer: ENetPacketPeer
var _candidates: Array = []
var _try := 0
var _try_t := 0.0
var _punch_t := 0.0
var _elapsed := 0.0
var _sub: HTTPClient
var _sub_asked := false
var _sub_bytes := PackedByteArray()
var _posts: Array = []   # [HTTPClient, 本文, 送ったか]
var _guest_id := ""


static func new_code() -> String:
	var bytes := Crypto.new().generate_random_bytes(10)
	var code := ""
	for i in 10:
		code += LETTERS[bytes[i] % LETTERS.length()]
		if i == 4:
			code += "-"
	return code


static func clean_code(text: String) -> String:
	var s := ""
	for c in text.to_upper():
		if LETTERS.contains(c):
			s += c
	return s


func host(code: String) -> void:
	_setup(code, true)
	_subscribe()
	state = "signaling"
	status = "相手が参加するのを待っています…"


func join(code: String) -> void:
	_setup(code, false)
	_guest_id = Crypto.new().generate_random_bytes(8).hex_encode()
	_subscribe()
	_start_stun()


func _setup(code: String, as_host: bool) -> void:
	close()
	_guest_id = ""
	is_host = as_host
	var c := clean_code(code)
	_topic = "taigun-" + ("topic:" + c).sha256_text().left(24)
	_key = ("key:" + c).sha256_buffer()


func close() -> void:
	if _peer != null and state == "connected":
		_peer.peer_disconnect()
		_conn.flush()
	if _conn != null:
		_conn.destroy()
	_conn = null
	_peer = null
	_candidates.clear()
	_try = 0
	_udp = null
	_sub = null
	_posts.clear()
	inbox.clear()
	_their_addrs = []
	_elapsed = 0.0
	state = "idle"


func _fail(text: String) -> void:
	close()
	state = "failed"
	status = text


func send(msg: Array) -> void:
	if state == "connected":
		_peer.send(0, var_to_bytes(msg), ENetPacketPeer.FLAG_RELIABLE)
		_conn.flush()


# ───────────── 外から見た自分の住所(STUN) ─────────────

func _start_stun() -> void:
	state = "stun"
	status = "自分の接続先を調べています…"
	_udp = PacketPeerUDP.new()
	if _udp.bind(0, "0.0.0.0") != OK:
		_fail("通信の準備ができません")
		return
	_local_port = _udp.get_local_port()
	_stun_ip = IP.resolve_hostname(STUN_HOST, IP.TYPE_IPV4)
	_stun_tries = 0
	_stun_t = 0.0
	public_found = false
	_my_addrs = []
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			_my_addrs.append([a, _local_port])


func _stun_step(delta: float) -> void:
	while _udp.get_available_packet_count() > 0:
		var found := parse_stun(_udp.get_packet(), _txid)
		if not found.is_empty():
			public_found = true
			_my_addrs.push_front(found)
			_stun_done()
			return
	_stun_t -= delta
	if _stun_t > 0.0:
		return
	if _stun_tries >= 4 or _stun_ip == "":
		_stun_done()  # 調べられなければ、同じ家の中の住所だけで続ける
		return
	_stun_tries += 1
	_stun_t = 0.7
	_txid = Crypto.new().generate_random_bytes(12)
	var req := PackedByteArray([0, 1, 0, 0, 0x21, 0x12, 0xA4, 0x42])
	req.append_array(_txid)
	_udp.set_dest_address(_stun_ip, STUN_PORT)
	_udp.put_packet(req)


static func parse_stun(p: PackedByteArray, txid: PackedByteArray) -> Array:
	if p.size() < 20 or p[0] != 1 or p[1] != 1 or p.slice(8, 20) != txid:
		return []
	var i := 20
	while i + 4 <= p.size():
		var type := p[i] << 8 | p[i + 1]
		var length := p[i + 2] << 8 | p[i + 3]
		if type == 0x0020 and length >= 8 and i + 12 <= p.size() and p[i + 5] == 1:
			var port := (p[i + 6] << 8 | p[i + 7]) ^ 0x2112
			var ip := "%d.%d.%d.%d" % [p[i + 8] ^ 0x21, p[i + 9] ^ 0x12, p[i + 10] ^ 0xA4, p[i + 11] ^ 0x42]
			return [ip, port]
		i += 4 + length + (4 - length % 4) % 4
	return []


func _stun_done() -> void:
	_udp.close()
	_udp = null
	_conn = ENetConnection.new()
	# 同じ番号の口を使うことで、調べた住所がそのまま使える
	if _conn.create_host_bound("0.0.0.0", _local_port, 8, 2) != OK:
		_fail("通信の準備ができません")
		return
	_elapsed = 0.0
	if is_host:
		_publish({"from": "h", "to": _guest_id, "addrs": _my_addrs})
		state = "punching"
		status = "相手と直接つないでいます…"
	else:
		_publish({"from": "g", "id": _guest_id, "addrs": _my_addrs})
		state = "signaling"
		status = "部屋を作った人の返事を待っています…"


# ───────────── 打ち合わせ(公開サーバー) ─────────────

## 部屋コードを知らないと読めないように暗号化し、改ざんも分かるようにする
func seal(data: Dictionary) -> String:
	var plain := JSON.stringify(data).to_utf8_buffer()
	var pad := 16 - plain.size() % 16
	for i in pad:
		plain.append(pad)
	var iv := Crypto.new().generate_random_bytes(16)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_ENCRYPT, _key, iv)
	var body := iv + aes.update(plain)
	aes.finish()
	var mac := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, _key, body)
	return Marshalls.raw_to_base64(body + mac)


func unseal(text: String) -> Dictionary:
	var raw := Marshalls.base64_to_raw(text)
	if raw.size() < 64 or (raw.size() - 32) % 16 != 0:
		return {}
	var body := raw.slice(0, raw.size() - 32)
	var crypto := Crypto.new()
	if not crypto.constant_time_compare(crypto.hmac_digest(HashingContext.HASH_SHA256, _key, body), raw.slice(raw.size() - 32)):
		return {}
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, _key, body.slice(0, 16))
	var plain := aes.update(body.slice(16))
	aes.finish()
	var pad := plain[plain.size() - 1]
	if pad < 1 or pad > 16:
		return {}
	var parsed: Variant = JSON.parse_string(plain.slice(0, plain.size() - pad).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


func _client() -> HTTPClient:
	var c := HTTPClient.new()
	c.connect_to_host(SIGNAL_HOST, 443, TLSOptions.client())
	return c


func _subscribe() -> void:
	_sub = _client()
	_sub_asked = false
	_sub_bytes = PackedByteArray()


func _publish(data: Dictionary) -> void:
	_posts.append([_client(), seal(data), false])


func _server_error(code: int) -> void:
	_fail("打ち合わせ用サーバーが使えません (%d)。しばらく待ってください" % code)


func _http_step() -> void:
	var i := _posts.size() - 1
	while i >= 0:
		var p: Array = _posts[i]
		var c: HTTPClient = p[0]
		c.poll()
		match c.get_status():
			HTTPClient.STATUS_CONNECTED:
				if p[2]:
					_posts.remove_at(i)  # 返事を受け取り終えた
				else:
					c.request(HTTPClient.METHOD_POST, "/" + _topic, ["User-Agent: taigun-game"], p[1])
					p[2] = true
			HTTPClient.STATUS_BODY:
				if c.get_response_code() != 200:
					_server_error(c.get_response_code())
					return
				c.read_response_body_chunk()
			HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR, HTTPClient.STATUS_DISCONNECTED:
				if not p[2]:
					_fail("打ち合わせ用サーバーにつながりません。ネット接続を確認してください")
					return
				_posts.remove_at(i)
		i -= 1

	if _sub == null:
		return
	_sub.poll()
	match _sub.get_status():
		HTTPClient.STATUS_CONNECTED:
			if not _sub_asked:
				_sub.request(HTTPClient.METHOD_GET, "/%s/json?since=2m" % _topic, ["User-Agent: taigun-game"])
				_sub_asked = true
			else:
				_subscribe()
		HTTPClient.STATUS_BODY:
			if _sub.get_response_code() != 200:
				_server_error(_sub.get_response_code())
				return
			_sub_bytes.append_array(_sub.read_response_body_chunk())
			var end := _sub_bytes.rfind(10)
			if end >= 0:
				var lines := _sub_bytes.slice(0, end).get_string_from_utf8().split("\n", false)
				_sub_bytes = _sub_bytes.slice(end + 1)
				for line in lines:
					var json: Variant = JSON.parse_string(line)
					if json is Dictionary and json.get("event") == "message":
						_signal_received(unseal(str(json.get("message"))))
					if _sub == null:
						return
		HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			_fail("打ち合わせ用サーバーにつながりません。ネット接続を確認してください")
		HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_DISCONNECTED:
			_subscribe()


func _signal_received(data: Dictionary) -> void:
	if not data.get("addrs") is Array:
		return
	if is_host and data.get("from") == "g" and _guest_id == "":
		_guest_id = str(data.get("id"))
		_their_addrs = data["addrs"]
		_start_stun()
	elif not is_host and data.get("from") == "h" and data.get("to") == _guest_id and _candidates.is_empty() and state == "signaling":
		_their_addrs = data["addrs"]
		state = "punching"
		status = "相手と直接つないでいます…"
		_elapsed = 0.0
		_candidates = order_candidates(_their_addrs, _my_addrs[0][0] if public_found else "")
		_try = 0
		_try_next(false)


## 同じ回線の中にいる(外の住所が同じ)なら家の中の住所から、違うなら外の住所から試す
static func order_candidates(theirs: Array, my_public: String) -> Array:
	var list := theirs.slice(0, 8)
	if list.size() > 1 and str(list[0][0]) == my_public:
		list.push_back(list.pop_front())
	return list


## ENetは一度に1つの相手にしか接続を始められないので、数秒ずつ順番に試す
func _try_next(rebuild: bool) -> void:
	_try_t = 4.0
	if _candidates.is_empty():
		return
	if rebuild:
		_conn.destroy()
		_conn = ENetConnection.new()
		if _conn.create_host_bound("0.0.0.0", _local_port, 8, 2) != OK:
			_fail("通信の準備ができません")
			return
	var a: Array = _candidates[_try % _candidates.size()]
	_try += 1
	_conn.connect_to_host(str(a[0]), int(a[1]), 2)


# ───────────── 直接接続 ─────────────

func poll(delta: float) -> void:
	if state == "idle" or state == "failed" or state == "closed":
		return
	if _udp != null:
		_stun_step(delta)
	if state != "connected":
		_elapsed += delta
		_http_step()
		if state == "failed":
			return
		if state == "punching":
			if is_host:
				_punch_t -= delta
				if _punch_t <= 0.0:
					_punch_t = 0.2
					for a: Array in _their_addrs.slice(0, 8):
						_conn.socket_send(str(a[0]), int(a[1]), "punch".to_utf8_buffer())
			else:
				_try_t -= delta
				if _try_t <= 0.0 and not _candidates.is_empty():
					_try_next(true)
					if state == "failed":
						return
			if _elapsed > PUNCH_TIMEOUT:
				_fail("直接つながりませんでした。どちらかの回線(ルーター)が直接通信を通さないようです")
				return
		elif not is_host and state == "signaling" and _elapsed > 40.0:
			_fail("部屋が見つかりません。コードと、相手が待っているかを確認してください")
			return
	_enet_step()


func _enet_step() -> void:
	while _conn != null:
		var ev: Array = _conn.service(0)
		var type: int = ev[0]
		if type == ENetConnection.EVENT_NONE or type == ENetConnection.EVENT_ERROR:
			return
		var peer: ENetPacketPeer = ev[1]
		if type == ENetConnection.EVENT_CONNECT:
			if not is_host and _peer == null:
				_peer = peer
				_connected()
				send(["hello"])
		elif type == ENetConnection.EVENT_RECEIVE:
			var msg: Variant = bytes_to_var(peer.get_packet())
			if not msg is Array or msg.is_empty():
				continue
			var hello: bool = msg[0] is String and msg[0] == "hello"
			if is_host and _peer == null and hello:
				_peer = peer
				_connected()
			elif peer == _peer and not hello:
				inbox.append(msg)
		elif type == ENetConnection.EVENT_DISCONNECT and peer == _peer:
			state = "closed"
			status = "相手との接続が切れました"
			return


func _connected() -> void:
	state = "connected"
	status = "つながりました！"
	_peer.set_timeout(32, 5000, 15000)
	_sub = null
	_posts.clear()
