extends RefCounted
## 2〜4人をつなぐ。部屋を作った人が中心で、参加者はその人とだけつながる。
## 1. 打ち合わせ: 無料の公開サーバー(ntfy.sh)で、部屋コードで暗号化した接続先を交換する
## 2. 直接接続: 両方から同時にパケットを送ってルーターに穴を開け(UDPホールパンチ)、ENetでつなぐ
## 打ち合わせの後のゲームの通信は、公開サーバーを通らない。

const SIGNAL_HOST := "ntfy.sh"
const STUN_HOST := "stun.l.google.com"   # 自分の外から見た住所を教えてくれる公開サーバー
const STUN_PORT := 19302
const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const PUNCH_TIMEOUT := 25.0
const MAX_GUESTS := 3
const OPEN_TOPIC := "taigun-nohata-open"  # コードなしで入れる部屋の掲示板
const OPEN_EVERY := 20.0                  # 掲示し直す間隔(秒)。ntfy.shの回数制限に収める
const SEARCH_TIME := 35.0

var state := "idle"   # idle / stun / signaling / punching / connected / closed / failed
var status := ""
var is_host := false
var inbox: Array = [] # 届いたデータ [相手の番号, 中身]。部屋を作った側から見て参加者は1〜3
var gone: Array = []  # 開始後に抜けた参加者の番号
var locked := false   # 開始した(もう参加できない)
var public_found := false
var open := false     # ホスト: コードなしで誰でも入れる
var tag := ""         # ゲームの版。違う版の部屋には入らない
var searching := false

var _code := ""
var _found := ""
var _open_t := 0.0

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
var _pending: Array = []  # ホスト: つなぎに来た人 {id, addrs, t, told}
var _peers: Array = []    # ホスト: 参加者(番号-1の順。抜けたら null)
var _keep_t := 0.0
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


## コードなしで参加: 掲示板で見つけた部屋に入る
func find() -> void:
	close()
	is_host = false
	searching = true
	_topic = OPEN_TOPIC
	_subscribe()
	state = "signaling"
	status = "空いている部屋をさがしています…"


## 掲示板の1行。同じ版の部屋なら部屋コードを返す
static func parse_open(text: String, version: String) -> String:
	var parts := text.split(":")
	if parts.size() != 3 or parts[0] != "open" or parts[1] != version:
		return ""
	var c := clean_code(parts[2])
	return c if c.length() == 10 and parts[2] == c else ""


func _message(text: String) -> void:
	if not searching:
		_signal_received(unseal(text))
	elif _found == "":
		_found = parse_open(text, tag)


## 見つけた部屋に入る / 自分の部屋を掲示する
func _open_step(delta: float) -> void:
	if _found != "":
		var c := _found
		join(c)
		return
	if is_host and open and not locked and guest_count() < MAX_GUESTS:
		_open_t -= delta
		if _open_t <= 0.0 and _announce("open:%s:%s" % [tag, _code]):
			_open_t = OPEN_EVERY
	else:
		_open_t = 0.0


func _announce(text: String) -> bool:
	_posts.append([_client(), text, false, OPEN_TOPIC])
	return true


func host(code: String) -> void:
	_setup(code, true)
	_subscribe()
	_start_stun()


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
	_code = c
	_topic = "taigun-" + ("topic:" + c).sha256_text().left(24)
	_key = ("key:" + c).sha256_buffer()


func close() -> void:
	if state == "connected" or locked or not _peers.is_empty():
		for p: Variant in ([_peer] + _peers):
			if p != null:
				p.peer_disconnect()
		if _conn != null:
			_conn.flush()
	if _conn != null:
		_conn.destroy()
	_conn = null
	_peer = null
	_peers.clear()
	_pending.clear()
	locked = false
	gone.clear()
	_candidates.clear()
	_try = 0
	_udp = null
	_sub = null
	_posts.clear()
	inbox.clear()
	_their_addrs = []
	_elapsed = 0.0
	searching = false
	_found = ""
	_open_t = 0.0
	state = "idle"


## つながっている参加者の数
func guest_count() -> int:
	return _peers.filter(func(p: Variant) -> bool: return p != null).size()


## ホスト: これで締め切って始める
func lock() -> void:
	locked = true
	state = "connected"
	_sub = null
	_posts.clear()
	_pending.clear()


func _fail(text: String) -> void:
	close()
	state = "failed"
	status = text


## ホストは全員へ、参加者はホストへ送る
func send(msg: Array) -> void:
	if state != "connected":
		return
	if is_host:
		relay(msg, 0)
	else:
		_put(_peer, msg)


func send_to(slot: int, msg: Array) -> void:
	if slot >= 1 and slot <= _peers.size() and _peers[slot - 1] != null:
		_put(_peers[slot - 1], msg)


## ホスト: 送ってきた人以外の全員へ回す
func relay(msg: Array, except: int) -> void:
	for i in _peers.size():
		if _peers[i] != null and i + 1 != except:
			_put(_peers[i], msg)


func _put(peer: ENetPacketPeer, msg: Array) -> void:
	peer.send(0, var_to_bytes(msg), ENetPacketPeer.FLAG_RELIABLE)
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
		state = "signaling"
		status = "相手が参加するのを待っています…"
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
	_posts.append([_client(), seal(data), false, _topic])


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
					c.request(HTTPClient.METHOD_POST, "/" + p[3], ["User-Agent: taigun-game"], p[1])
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
				_sub.request(HTTPClient.METHOD_GET, "/%s/json?since=%s" % [_topic, "30s" if searching else "2m"], ["User-Agent: taigun-game"])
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
						_message(str(json.get("message")))
					if _sub == null:
						return
		HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			_fail("打ち合わせ用サーバーにつながりません。ネット接続を確認してください")
		HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_DISCONNECTED:
			_subscribe()


func _signal_received(data: Dictionary) -> void:
	if not data.get("addrs") is Array:
		return
	if is_host and data.get("from") == "g" and not locked:
		var id := str(data.get("id"))
		if _pending.size() < 8 and not _pending.any(func(p: Dictionary) -> bool: return p["id"] == id):
			_pending.append({"id": id, "addrs": data["addrs"], "t": PUNCH_TIMEOUT, "told": false})
	elif not is_host and data.get("from") == "h" and data.get("to") == _guest_id and _candidates.is_empty() and state == "signaling":
		_their_addrs = data["addrs"]
		state = "punching"
		status = "相手と直接つないでいます…"
		_elapsed = 0.0
		_candidates = order_candidates(_their_addrs, _my_addrs[0][0] if public_found else "")
		_try = 0
		_try_next(false)


## ホスト: つなぎに来た人へ自分の住所を返し、ルーターに穴を開ける
func _punch_step(delta: float) -> void:
	_punch_t -= delta
	var punch := _punch_t <= 0.0
	if punch:
		_punch_t = 0.2
	for p: Dictionary in _pending:
		if not p["told"]:
			p["told"] = true
			_publish({"from": "h", "to": p["id"], "addrs": _my_addrs})
		if p["t"] > 0.0:
			p["t"] -= delta
			if punch:
				for a: Array in (p["addrs"] as Array).slice(0, 8):
					_conn.socket_send(str(a[0]), int(a[1]), "punch".to_utf8_buffer())
	# 待っている間も、外から見た住所が変わらないように時々通信する
	_keep_t -= delta
	if _keep_t <= 0.0 and _stun_ip != "":
		_keep_t = 15.0
		var req := PackedByteArray([0, 1, 0, 0, 0x21, 0x12, 0xA4, 0x42])
		req.append_array(Crypto.new().generate_random_bytes(12))
		_conn.socket_send(_stun_ip, STUN_PORT, req)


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
	if is_host:
		if not locked:
			_open_step(delta)
			_http_step()
			if state == "failed":
				return
			if _conn != null and _udp == null:
				_punch_step(delta)
	elif state != "connected":
		_elapsed += delta
		_http_step()
		if state == "failed":
			return
		_open_step(delta)
		if searching:
			if _elapsed > SEARCH_TIME:
				_fail("空いている部屋がありません。部屋を作るか、少し待ってもう一度押してください")
			return
		if state == "punching":
			_try_t -= delta
			if _try_t <= 0.0 and not _candidates.is_empty():
				_try_next(true)
				if state == "failed":
					return
			if _elapsed > PUNCH_TIMEOUT:
				_fail("直接つながりませんでした。どちらかの回線(ルーター)が直接通信を通さないようです")
				return
		elif state == "signaling" and _elapsed > 40.0:
			_fail("部屋が見つかりません。コードと、相手が待っているかを確認してください")
			return
	if _udp == null:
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
				_put(_peer, ["hello"])
		elif type == ENetConnection.EVENT_RECEIVE:
			var msg: Variant = bytes_to_var(peer.get_packet())
			if not msg is Array or msg.is_empty():
				continue
			var hello: bool = msg[0] is String and msg[0] == "hello"
			if not is_host:
				if peer == _peer and not hello:
					inbox.append([0, msg])
			elif hello:
				if not locked and not _peers.has(peer) and _peers.size() < MAX_GUESTS:
					_peers.append(peer)
					peer.set_timeout(32, 5000, 15000)
				elif not _peers.has(peer):
					peer.peer_disconnect_later()
			elif _peers.has(peer):
				inbox.append([_peers.find(peer) + 1, msg])
		elif type == ENetConnection.EVENT_DISCONNECT:
			if not is_host and peer == _peer:
				state = "closed"
				status = "部屋を作った人との接続が切れました"
				return
			if is_host and _peers.has(peer):
				if not locked:
					_peers.erase(peer)
				else:
					var slot := _peers.find(peer) + 1
					_peers[slot - 1] = null
					gone.append(slot)
					if guest_count() == 0:
						state = "closed"
						status = "全員との接続が切れました"
						return


func _connected() -> void:
	state = "connected"
	status = "つながりました！"
	_peer.set_timeout(32, 5000, 15000)
	_sub = null
	_posts.clear()
