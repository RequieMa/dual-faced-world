shader_type canvas_item;
// Camera-style tonemap: exposure -> filmic (ACES-ish) curve -> highlight crosstalk ->
// white balance -> cos^4 vignette -> film grain. Inspired by the reference camera pass.
uniform float exposure = 12.0;
uniform float crosstalk = 0.2;
uniform float grain_amount = 0.015;
uniform float vignette_amount = 0.35;

vec3 aces(vec3 x) {
	return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

void fragment() {
	vec3 c = texture(TEXTURE, UV).rgb * exposure;
	c = aces(c);
	c = pow(max(c, vec3(0.0)), vec3(0.85));
	float lum = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(c, vec3(lum), crosstalk);
	float mx = max(max(c.r, c.g), c.b);
	c = mix(c, vec3(mx), smoothstep(0.7, 1.0, mx) * 0.45);
	c *= vec3(1.04, 1.0, 0.96);
	vec2 d = UV - 0.5;
	c *= 1.0 - vignette_amount * dot(d, d) * 2.0;
	float n = fract(sin(dot(UV + vec2(TIME * 0.013, TIME * 0.017), vec2(12.9898, 78.233))) * 43758.5453);
	c += (n - 0.5) * grain_amount;
	COLOR = vec4(clamp(c, 0.0, 1.0), 1.0);
}
