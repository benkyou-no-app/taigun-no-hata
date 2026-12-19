shader_type canvas_item;
// 地面: タイルの種類を書いた小さな画像をもとに、2ピクセル単位のドット絵を描く

uniform sampler2D tiles : filter_nearest;
uniform sampler2D noise : filter_linear, repeat_enable;
uniform float world_size = 6144.0;

float hash(vec2 p) {
	p = fract(p * vec2(0.3183099, 0.3678794)) + 0.1;
	p += dot(p, p.yx + 19.19);
	return fract(p.x * p.y * 95.43);
}

int kind(vec2 w) {
	return int(texture(tiles, w / world_size).r * 255.0 + 0.5);
}

bool wet(int k) {
	return k == 1 || k == 2;
}

void fragment() {
	vec2 w = floor(UV * world_size / 2.0) * 2.0 + 1.0;
	vec3 n = texture(noise, w / 340.0).rgb;
	float big = texture(noise, w / 2900.0).g;
	vec2 warp = (texture(noise, w / 150.0).rg - 0.5) * 40.0;
	int raw = kind(w);
	int k = kind(w + warp);
	if (raw == 6 || k == 6) { k = raw; }  // 畑はまっすぐな区画にする
	float h = hash(floor(w / 2.0));

	// 草地
	vec3 c = mix(vec3(0.27, 0.42, 0.17), vec3(0.45, 0.58, 0.23), smoothstep(0.3, 0.7, big));
	c = mix(c, vec3(0.55, 0.57, 0.27), smoothstep(0.62, 0.8, n.b) * 0.6);
	c += (n.r - 0.5) * 0.09 + (h - 0.5) * 0.05;
	vec2 cell = floor(w / vec2(12.0, 10.0));
	float tuft = hash(cell);
	vec2 local = w - cell * vec2(12.0, 10.0);
	if (tuft > 0.82 && abs(local.x - 6.0) < 4.0 && local.y > 3.0 && local.y < 8.0
			&& (mod(local.x, 4.0) < 2.0 || local.y > 6.0)) {
		c *= local.y > 6.0 ? 0.82 : 1.18;
	}
	if (tuft < 0.02 && n.g > 0.55 && abs(local.x - 6.0) < 2.0 && abs(local.y - 5.0) < 2.0) {
		c = tuft < 0.007 ? vec3(0.95, 0.93, 0.85) : (tuft < 0.014 ? vec3(0.95, 0.8, 0.25) : vec3(0.82, 0.45, 0.55));
	}

	if (k == 4) {          // 森の下草
		c = mix(c, vec3(0.17, 0.27, 0.12) + (h - 0.5) * 0.08, 0.8);
	} else if (k == 3) {   // 岩山のふもと
		c = vec3(0.44, 0.40, 0.33) + (n.r - 0.5) * 0.25 + (h - 0.5) * 0.08;
	} else if (k == 5) {   // 石場
		c = mix(c, vec3(0.55, 0.53, 0.45) + (h - 0.5) * 0.12, 0.75);
	} else if (k == 8) {   // 金の鉱脈
		c = mix(c, vec3(0.55, 0.43, 0.22) + (h - 0.5) * 0.14, 0.8);
		if (h > 0.97) { c = vec3(1.0, 0.85, 0.3); }
	} else if (k == 7) {   // 鉱床
		c = vec3(0.45, 0.36, 0.24) + (n.r - 0.5) * 0.2 + (h - 0.5) * 0.1;
	} else if (k == 6) {   // 麦畑
		float row = mod(w.y + floor(n.r * 4.0) * 2.0, 12.0);
		float wave = sin(w.x * 0.03 + w.y * 0.01 - TIME * 1.6);
		c = row < 4.0 ? vec3(0.50, 0.36, 0.18) : mix(vec3(0.80, 0.62, 0.22), vec3(0.95, 0.80, 0.35), h * 0.6 + wave * 0.2 + 0.2);
		if (row >= 4.0 && row < 6.0) { c *= 1.12; }
	}

	if (wet(k)) {
		bool ford = k == 2;
		c = ford ? vec3(0.34, 0.55, 0.56) : vec3(0.12, 0.31, 0.50);
		c += (n.g - 0.5) * 0.1;
		float a = texture(noise, (w + vec2(TIME * 22.0, TIME * 9.0)) / 260.0).r;
		float b = texture(noise, (w - vec2(TIME * 13.0, TIME * 17.0)) / 190.0).b;
		float ripple = a + b;
		if (ripple > 1.18 && mod(w.y, 6.0) < 2.0) { c += 0.13; }
		if (ford && hash(floor(w / 8.0)) > 0.9) { c = mix(c, vec3(0.62, 0.60, 0.50), 0.6); }
		float shore = 14.0 + sin(TIME * 2.0 + (w.x + w.y) * 0.04) * 4.0;
		if (!wet(kind(w + warp + vec2(shore, 0.0))) || !wet(kind(w + warp - vec2(shore, 0.0)))
				|| !wet(kind(w + warp + vec2(0.0, shore))) || !wet(kind(w + warp - vec2(0.0, shore)))) {
			c = mix(c, vec3(0.80, 0.90, 0.92), 0.45 + h * 0.25);
		}
	} else if (wet(kind(w + warp + vec2(16.0, 0.0))) || wet(kind(w + warp - vec2(16.0, 0.0)))
			|| wet(kind(w + warp + vec2(0.0, 16.0))) || wet(kind(w + warp - vec2(0.0, 16.0)))) {
		c = vec3(0.72, 0.63, 0.42) + (h - 0.5) * 0.12;  // 砂浜
	}

	// ゆっくり流れる雲の影
	float cloud = texture(noise, (w + vec2(TIME * 16.0, TIME * 6.0)) / 2100.0).b;
	c *= 1.0 - smoothstep(0.55, 0.75, cloud) * 0.16;
	COLOR = vec4(c, 1.0);
}
