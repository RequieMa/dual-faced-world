class_name FireColor
extends RefCounted
## Blackbody / soot colour pipeline of the reference project (src/blackbody.js), in GDScript.
## Planck spectrum integrated against the CIE 1931 2-degree observer, XYZ -> linear sRGB,
## optional Bradford white balance to a camera white point. Pure CPU: used to build the LUT
## that both the compute light extraction and the surface/volume shaders sample.

const CIE_STEP := 2.0
const LAMBDA_MIN := 380.0
const LAMBDA_MAX := 780.0

# Planck constants (SI)
const H := 6.62607015e-34
const C := 2.99792458e8
const KB := 1.380649e-23

# Rows of the matrices (M * v).
const XYZ_TO_RGB := [
	Vector3(3.2404542, -1.5371385, -0.4985314),
	Vector3(-0.9692660, 1.8760108, 0.0415560),
	Vector3(0.0556434, -0.2040259, 1.0572252),
]
const XYZ_TO_LMS := [
	Vector3(0.8951, 0.2664, -0.1614),
	Vector3(-0.7502, 1.7135, 0.0367),
	Vector3(0.0389, -0.0685, 1.0296),
]
const D65 := Vector3(0.95047, 1.0, 1.08883)


static func _gauss(x: float, mu: float, s1: float, s2: float) -> float:
	var t := (x - mu) / (s1 if x < mu else s2)
	return exp(-0.5 * t * t)


## CIE 1931 2-degree colour matching functions (Wyman-Sloan-Shirley 2013 analytic fit).
static func cie(lnm: float) -> Vector3:
	var x := 1.056 * _gauss(lnm, 599.8, 37.9, 31.0) \
		+ 0.362 * _gauss(lnm, 442.0, 16.0, 26.7) \
		- 0.065 * _gauss(lnm, 501.1, 20.4, 26.2)
	var y := 0.821 * _gauss(lnm, 568.8, 46.9, 40.5) \
		+ 0.286 * _gauss(lnm, 530.9, 16.3, 31.1)
	var z := 1.217 * _gauss(lnm, 437.0, 11.8, 36.0) \
		+ 0.681 * _gauss(lnm, 459.0, 26.0, 13.8)
	return Vector3(x, y, z)


## Planck spectral radiance at wavelength lnm (nm) and temperature (K).
static func planck(lnm: float, temperature: float) -> float:
	var l := lnm * 1e-9
	return (2.0 * H * C * C) / (pow(l, 5.0) * (exp((H * C) / (l * KB * temperature)) - 1.0))


## Integrate Planck (optionally with soot emissivity ~ lambda^-1.39) against the CIE observer.
static func blackbody_xyz(temperature: float, soot: bool = false) -> Vector3:
	var xyz := Vector3.ZERO
	var l := LAMBDA_MIN
	while l <= LAMBDA_MAX:
		var p := planck(l, temperature)
		if soot:
			p *= pow(l / 550.0, -1.39)
		xyz += cie(l) * p
		l += CIE_STEP
	return xyz


static func _mul(m: Array, v: Vector3) -> Vector3:
	var r0: Vector3 = m[0]
	var r1: Vector3 = m[1]
	var r2: Vector3 = m[2]
	return Vector3(
		r0.x * v.x + r0.y * v.y + r0.z * v.z,
		r1.x * v.x + r1.y * v.y + r1.z * v.z,
		r2.x * v.x + r2.y * v.y + r2.z * v.z)


static func _inv3(m: Array) -> Array:
	var a: Vector3 = m[0]
	var b: Vector3 = m[1]
	var c: Vector3 = m[2]
	# det = a . (b x c)
	var det := a.x * (b.y * c.z - b.z * c.y) \
		- a.y * (b.x * c.z - b.z * c.x) \
		+ a.z * (b.x * c.y - b.y * c.x)
	return [
		Vector3(
			(b.y * c.z - b.z * c.y) / det,
			(a.z * c.y - a.y * c.z) / det,
			(a.y * b.z - a.z * b.y) / det),
		Vector3(
			(b.z * c.x - b.x * c.z) / det,
			(a.x * c.z - a.z * c.x) / det,
			(a.z * b.x - a.x * b.z) / det),
		Vector3(
			(b.x * c.y - b.y * c.x) / det,
			(a.y * c.x - a.x * c.y) / det,
			(a.x * b.y - a.y * b.x) / det),
	]


## XYZ -> linear sRGB, adapting the white of a blackbody at `wb_temperature` to D65 (camera WB).
static func white_balance(xyz: Vector3, wb_temperature: float = 5000.0) -> Vector3:
	if wb_temperature <= 0.0:
		return _mul(XYZ_TO_RGB, xyz)
	var w := blackbody_xyz(wb_temperature)
	var wn := w / w.y
	var src := _mul(XYZ_TO_LMS, wn)
	var dst := _mul(XYZ_TO_LMS, D65)
	var lms := _mul(XYZ_TO_LMS, xyz)
	lms = Vector3(lms.x * dst.x / src.x, lms.y * dst.y / src.y, lms.z * dst.z / src.z)
	var lms_to_xyz := _inv3(XYZ_TO_LMS)
	return _mul(XYZ_TO_RGB, _mul(lms_to_xyz, lms))


## 2-row LUT (row 0 blackbody, row 1 soot), normalised to the luminance of a 1500 K blackbody.
## Alpha stores the relative luminance (used as the fire-light extraction weight).
static func blackbody_lut(n: int = 256, tmin: float = 400.0, tmax: float = 3000.0,
		wb_temperature: float = 5000.0) -> Image:
	var image := Image.create(n, 2, false, Image.FORMAT_RGBAF)
	var ref := blackbody_xyz(1500.0, false).y
	for row in 2:
		var soot := row == 1
		for i in n:
			var t := tmin + (tmax - tmin) * float(i) / float(maxi(n - 1, 1))
			var xyz := blackbody_xyz(t, soot) / ref
			var rgb := white_balance(xyz, wb_temperature)
			rgb = Vector3(maxf(rgb.x, 0.0), maxf(rgb.y, 0.0), maxf(rgb.z, 0.0))
			image.set_pixel(i, row, Color(rgb.x, rgb.y, rgb.z, xyz.y))
	return image
