extends RefCounted
## ゲームの数値をまとめた場所。バランス調整はここだけ直せばよい。

const FOOD := 0
const WOOD := 1
const STONE := 2
const GOLD := 3
const IRON := 4
const COAL := 5
const RES_NAMES: Array[String] = ["食料", "木材", "石材", "金", "鉄", "石炭"]

const PEASANT := 0
const PIKE := 1
const MUSKET := 2
const CAVALRY := 3
const CANNON := 4
const OFFICER := 5
const DRUMMER := 6
const DRAGOON := 7
const GRENADIER := 8
const UNIT_COUNT := 9

# cost は [食料, 木材, 石材, 金, 鉄, 石炭]
const UNITS: Array[Dictionary] = [
	{"name": "農民", "hp": 40.0, "speed": 52.0, "melee": 2.0, "shot": 0.0, "range": 0.0, "reload": 1.2, "def": 0.0, "cost": [40, 0, 0, 0, 0, 0], "time": 4.0, "eat": 0.02, "pay": 0.0},
	{"name": "槍兵", "hp": 90.0, "speed": 56.0, "melee": 11.0, "shot": 0.0, "range": 0.0, "reload": 1.1, "def": 3.0, "cost": [40, 0, 0, 0, 8, 0], "time": 2.0, "eat": 0.025, "pay": 0.0},
	{"name": "銃兵", "hp": 60.0, "speed": 48.0, "melee": 4.0, "shot": 22.0, "range": 260.0, "reload": 4.5, "def": 0.0, "cost": [50, 0, 0, 10, 4, 0], "time": 3.0, "eat": 0.025, "pay": 0.012},
	{"name": "騎兵", "hp": 170.0, "speed": 100.0, "melee": 16.0, "shot": 0.0, "range": 0.0, "reload": 1.0, "def": 2.0, "cost": [120, 0, 0, 35, 10, 0], "time": 6.0, "eat": 0.05, "pay": 0.03},
	{"name": "大砲", "hp": 260.0, "speed": 26.0, "melee": 0.0, "shot": 90.0, "range": 560.0, "reload": 9.0, "def": 4.0, "cost": [0, 250, 0, 120, 200, 60], "time": 18.0, "eat": 0.0, "pay": 0.25},
	{"name": "将校", "hp": 130.0, "speed": 56.0, "melee": 12.0, "shot": 0.0, "range": 0.0, "reload": 1.0, "def": 3.0, "cost": [80, 0, 0, 60, 10, 0], "time": 8.0, "eat": 0.03, "pay": 0.05},
	{"name": "鼓手", "hp": 70.0, "speed": 56.0, "melee": 2.0, "shot": 0.0, "range": 0.0, "reload": 1.2, "def": 0.0, "cost": [60, 0, 0, 30, 0, 0], "time": 5.0, "eat": 0.025, "pay": 0.02},
	{"name": "竜騎兵", "hp": 120.0, "speed": 86.0, "melee": 8.0, "shot": 18.0, "range": 210.0, "reload": 5.0, "def": 1.0, "cost": [110, 0, 0, 45, 8, 0], "time": 6.0, "eat": 0.05, "pay": 0.035},
	{"name": "擲弾兵", "hp": 85.0, "speed": 48.0, "melee": 7.0, "shot": 30.0, "range": 130.0, "reload": 6.0, "def": 1.0, "cost": [60, 0, 0, 25, 10, 10], "time": 4.0, "eat": 0.03, "pay": 0.018},
]

const TOWN := 0
const HOUSE := 1
const MILL := 2
const DEPOT := 3
const MINE := 4
const BARRACKS := 5
const STABLE := 6
const FOUNDRY := 7
const SMITHY := 8
const TOWER := 9
const WALL := 10
const MARKET := 11

const BUILDINGS: Array[Dictionary] = [
	{"name": "町の中心", "w": 4, "h": 4, "hp": 4000.0, "cost": [0, 400, 300, 0, 0, 0], "work": 60.0, "pop": 60, "trains": [0], "key": ""},
	{"name": "民家", "w": 2, "h": 2, "hp": 700.0, "cost": [0, 80, 30, 0, 0, 0], "work": 10.0, "pop": 30, "trains": [], "key": "Z"},
	{"name": "風車小屋", "w": 2, "h": 2, "hp": 900.0, "cost": [0, 150, 40, 0, 0, 0], "work": 16.0, "pop": 0, "trains": [], "key": "X"},
	{"name": "倉庫", "w": 3, "h": 2, "hp": 1200.0, "cost": [0, 150, 50, 0, 0, 0], "work": 16.0, "pop": 0, "trains": [], "key": "C"},
	{"name": "鉱山", "w": 2, "h": 2, "hp": 1000.0, "cost": [0, 120, 60, 0, 0, 0], "work": 18.0, "pop": 0, "trains": [], "key": "V"},
	{"name": "兵舎", "w": 4, "h": 3, "hp": 2500.0, "cost": [0, 300, 150, 0, 0, 0], "work": 35.0, "pop": 40, "trains": [1, 2, 8, 5, 6], "key": "B"},
	{"name": "厩舎", "w": 4, "h": 3, "hp": 2000.0, "cost": [0, 350, 150, 100, 0, 0], "work": 35.0, "pop": 20, "trains": [3, 7], "key": "N"},
	{"name": "砲兵工廠", "w": 3, "h": 3, "hp": 2000.0, "cost": [0, 300, 300, 150, 100, 0], "work": 40.0, "pop": 10, "trains": [4], "key": "M"},
	{"name": "鍛冶場", "w": 3, "h": 2, "hp": 1400.0, "cost": [0, 200, 100, 50, 0, 0], "work": 24.0, "pop": 0, "trains": [], "key": "G"},
	{"name": "監視塔", "w": 2, "h": 2, "hp": 1800.0, "cost": [0, 100, 250, 0, 50, 0], "work": 30.0, "pop": 0, "trains": [], "key": "T"},
	{"name": "城壁", "w": 1, "h": 1, "hp": 1500.0, "cost": [0, 0, 15, 0, 0, 0], "work": 3.0, "pop": 0, "trains": [], "key": "R"},
	{"name": "市場", "w": 3, "h": 2, "hp": 1200.0, "cost": [0, 200, 50, 0, 0, 0], "work": 20.0, "pop": 0, "trains": [], "key": "U"},
]

# 鍛冶場の研究。1段階ごとに効果が加わる
const UPGRADES: Array[Dictionary] = [
	{"name": "刃の鍛造 (白兵攻撃+2)", "cost": [200, 0, 0, 150, 150, 50]},
	{"name": "胸甲 (防御+1)", "cost": [200, 0, 0, 150, 200, 80]},
	{"name": "上質な火薬 (射撃+4)", "cost": [200, 0, 0, 250, 100, 200]},
]
const UPGRADE_MAX := 3

# 市場: 100ずつ金と交換する
const TRADE_LOT := 100
const SELL_GOLD := 40   # 100売ると手に入る金
const BUY_GOLD := 80    # 100買うのに払う金
const TRADABLE: Array[int] = [0, 1, 2, 4, 5]

# 天気: 4分ごとに、最後の1分は雨。雨の間は銃が当たりにくく、大砲と擲弾の装填が遅い
const WEATHER_CYCLE := 240.0
const RAIN_FROM := 180.0

const MAX_TEAMS := 4
const TEAM_NAMES: Array[String] = ["蒼の国", "紅の国", "紫の国", "黄の国"]
const TEAM_COLORS: Array[Color] = [Color(0.22, 0.45, 0.92), Color(0.88, 0.22, 0.2), Color(0.62, 0.3, 0.85), Color(0.95, 0.76, 0.12)]
const POP_MAX := 2500


static func mounted(type: int) -> bool:
	return type == CAVALRY or type == DRAGOON


static func is_military(type: int) -> bool:
	return type != PEASANT


static func cost_text(cost: Array) -> String:
	var parts: PackedStringArray = []
	for i in 6:
		if cost[i] > 0:
			parts.append("%s%d" % [RES_NAMES[i], cost[i]])
	return " ".join(parts)
