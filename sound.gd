extends Node
## 効果音も計算で作る。

const RATE := 22050

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _last := {}
var muted := false
var _music: AudioStreamPlayer
var music_on := true


func _ready() -> void:
	_streams["musket"] = _noise(0.22, 0.55, 18.0, 0.45)
	_streams["cannon"] = _noise(0.9, 0.08, 5.0, 0.95)
	_streams["boom"] = _noise(0.6, 0.14, 7.0, 0.75)
	_streams["clash"] = _tone(1900.0, 0.12, 0.25)
	_streams["click"] = _tone(700.0, 0.05, 0.25)
	_streams["order"] = _tone(330.0, 0.09, 0.3)
	_streams["drum"] = _noise(0.16, 0.05, 22.0, 0.6)
	_streams["horn"] = _tone(220.0, 0.8, 0.35)
	for i in 14:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


## 太鼓と笛の行進曲(自作の旋律)を組み立てて繰り返し流す
func start_music() -> void:
	_music = AudioStreamPlayer.new()
	_music.volume_db = -18.0
	add_child(_music)
	var beat := 0.5
	var notes := [62, 66, 69, 66, 67, 71, 69, 0, 69, 74, 73, 71, 69, 66, 64, 0,
		62, 66, 69, 74, 71, 67, 69, 0, 67, 66, 64, 66, 62, 0, 62, 0]
	var n := int(notes.size() * beat * RATE)
	var mix := PackedFloat32Array()
	mix.resize(n)
	for i in notes.size():
		var start := int(i * beat * RATE)
		if notes[i] > 0:
			var f := 440.0 * pow(2.0, (notes[i] - 69) / 12.0)
			var len := int(beat * 0.9 * RATE)
			for k in len:
				var t := float(k) / RATE
				var env := minf(1.0, t * 30.0) * minf(1.0, float(len - k) / (RATE * 0.08))
				var ph := TAU * f * t + sin(TAU * 5.5 * t) * 0.6
				mix[start + k] += (sin(ph) + 0.25 * sin(ph * 2.0)) * env * 0.25
		# 太鼓: 表拍と、偶数拍の細かい連打
		var hits := [0.0, 0.5] if i % 2 == 0 else [0.0, 0.5, 0.75]
		for h: float in hits:
			var at := start + int(h * beat * RATE)
			for k in int(0.09 * RATE):
				if at + k < n:
					mix[at + k] += randf_range(-1.0, 1.0) * exp(-38.0 * k / RATE) * (0.35 if h == 0.0 else 0.18)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		data.encode_s16(i * 2, int(clampf(mix[i], -1.0, 1.0) * 30000))
	var s := _wav(data)
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_end = n
	_music.stream = s
	_music.play()


func toggle_music() -> void:
	music_on = not music_on
	if _music != null:
		_music.stream_paused = not music_on


func _wav(data: PackedByteArray) -> AudioStreamWAV:
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.data = data
	return s


func _noise(len: float, smooth: float, decay: float, vol: float) -> AudioStreamWAV:
	var n := int(len * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var v := 0.0
	for i in n:
		v += (randf_range(-1.0, 1.0) - v) * smooth
		var s := v * exp(-decay * i / RATE) * vol / sqrt(smooth)
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32000))
	return _wav(data)


func _tone(freq: float, len: float, vol: float) -> AudioStreamWAV:
	var n := int(len * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / RATE
		var env := minf(1.0, t * 60.0) * (1.0 - t / len)
		var s := (sin(TAU * freq * t) + 0.4 * sin(TAU * freq * 2.01 * t)) * env * vol
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32000))
	return _wav(data)


func play(name: String, volume_db := 0.0, gap_ms := 40) -> void:
	if muted:
		return
	var now := Time.get_ticks_msec()
	if now - int(_last.get(name, -1000)) < gap_ms:
		return
	_last[name] = now
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = _streams[name]
	p.volume_db = volume_db
	p.pitch_scale = randf_range(0.9, 1.1)
	p.play()
