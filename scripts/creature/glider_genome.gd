extends RefCounted
## 参考 3d(1).html 的 genome：一只蜜袋鼯的全部可遗传参数。
##
## 参考里 seed==1 是手调的“奶茶”默认个体，其它 seed 在给定区间里随机。
## 这里用 RandomNumberGenerator 复刻同样的语义（顺序固定、可复现），
## 不追求与 JS 的 mulberry32 数值序列逐位相同。

## 六种配色，顺序与 3d(1).html 的 PALETTES 一致；stripe 为空表示无背纹。
const PALETTES: Array = [
	{"name": "奶茶", "fur": "eccea6", "shade": "d4a97c", "pink": "e9a091",
		"line": "3b2a21", "eye": "1d1411", "stripe": ""},
	{"name": "经典灰", "fur": "cbc6be", "shade": "a59d93", "pink": "e5a296",
		"line": "2b2725", "eye": "151212", "stripe": "3b3430"},
	{"name": "肉桂", "fur": "dcab7f", "shade": "b98257", "pink": "e7978a",
		"line": "3a2418", "eye": "1a100c", "stripe": "7b4a2b"},
	{"name": "白化", "fur": "f6efe4", "shade": "dccfbe", "pink": "f0a8a1",
		"line": "4a3a33", "eye": "a8313c", "stripe": ""},
	{"name": "焦糖", "fur": "e4bb8e", "shade": "c69866", "pink": "e7988a",
		"line": "3d2b22", "eye": "1d1411", "stripe": "a2703f"},
	{"name": "铂金", "fur": "e6e0d6", "shade": "c4bbae", "pink": "eaa59a",
		"line": "3a3430", "eye": "1a1514", "stripe": "9b8f82"},
]

var seed := 1
var palette_name := ""
var fur := Color.WHITE
var shade := Color.WHITE
var pink := Color.WHITE
var line := Color.BLACK
var eye_color := Color.BLACK
var stripe := Color.TRANSPARENT
var has_stripe := false

var n_seg := 8
var seg_len := 0.1
var body_w := 0.24
var head_r := 0.19
var ear := 1.35
var eye_scale := 1.15
var snout := 1.0
var tail_n := 19
var tail_seg := 0.066
var tail_w := 0.42
var leg := 0.36
var memb := 1.0


func _init(p_seed: int) -> void:
	seed = p_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed * 9301 + 49297
	var is_base := p_seed == 1
	var palette: Dictionary = PALETTES[int(rng.randf() * PALETTES.size())] if not is_base else PALETTES[0]
	palette_name = String(palette["name"])
	fur = Color(String(palette["fur"]))
	shade = Color(String(palette["shade"]))
	pink = Color(String(palette["pink"]))
	line = Color(String(palette["line"]))
	eye_color = Color(String(palette["eye"]))
	var stripe_hex := String(palette["stripe"])
	has_stripe = not stripe_hex.is_empty()
	stripe = Color(stripe_hex) if has_stripe else Color.TRANSPARENT
	if is_base:
		palette_name = String(PALETTES[0]["name"])

	n_seg = int(round(_pick(rng, is_base, 8.0, 7.0, 9.0)))
	seg_len = _pick(rng, is_base, 0.1, 0.09, 0.115)
	body_w = _pick(rng, is_base, 0.24, 0.21, 0.27)
	head_r = _pick(rng, is_base, 0.19, 0.16, 0.22)
	ear = _pick(rng, is_base, 1.35, 1.1, 1.65)
	eye_scale = _pick(rng, is_base, 1.15, 0.9, 1.35)
	snout = _pick(rng, is_base, 1.0, 0.8, 1.25)
	tail_n = int(round(_pick(rng, is_base, 19.0, 15.0, 23.0)))
	tail_seg = _pick(rng, is_base, 0.066, 0.058, 0.076)
	tail_w = _pick(rng, is_base, 0.42, 0.36, 0.5)
	leg = _pick(rng, is_base, 0.36, 0.32, 0.4)
	memb = _pick(rng, is_base, 1.0, 0.85, 1.15)


## 参考里的 R(d,a,b)：无论是否默认个体都消费一次随机数，保持参数独立性。
func _pick(rng: RandomNumberGenerator, is_base: bool, default_value: float,
		low: float, high: float) -> float:
	var value := low + (high - low) * rng.randf()
	return default_value if is_base else value
