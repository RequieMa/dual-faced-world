shader_type spatial;
// GPU compute 閻忣偆鍔?demo 閻ㄥ嫪缍嬬粔顖涜閺屾搫绱伴柌鍥ㄧ壉 compute 閸愭瑥鍤惃?3D 濞撯晛瀹?soot 缁惧湱鎮婇妴?
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler3D fire_state : filter_linear, repeat_disable;
uniform sampler3D fire_s2 : filter_linear, repeat_disable;
uniform sampler2D blackbody_lut : source_color, filter_linear, repeat_disable;
uniform vec3 box_min = vec3(-0.95, 0.0, -0.95);
uniform vec3 box_max = vec3(0.95, 2.25, 0.95);
uniform vec3 state_size = vec3(64.0, 64.0, 64.0);
uniform float intensity = 1.0;
uniform float spread = 1.35;

// 8-tap cubic B-spline reconstruction from the reference volume pass.
vec4 sample_fire_cubic(vec3 uvw) {
	vec3 c = uvw * state_size - 0.5;
	vec3 i = floor(c);
	vec3 f = c - i;
	vec3 f2 = f * f;
	vec3 f3 = f2 * f;
	vec3 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
	vec3 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
	vec3 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0;
	vec3 w3 = f3 / 6.0;
	vec3 g0 = w0 + w1;
	vec3 g1 = w2 + w3;
	vec3 h0 = (i - 0.5 + w1 / max(g0, vec3(1e-4))) / state_size;
	vec3 h1 = (i + 1.5 + w3 / max(g1, vec3(1e-4))) / state_size;
	vec4 acc = vec4(0.0);
	for (int k = 0; k < 8; k++) {
		vec3 pick = mix(h0, h1, vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1)));
		vec3 w = mix(g0, g1, vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1)));
		acc += texture(fire_state, clamp(pick, vec3(0.0), vec3(1.0))) * (w.x * w.y * w.z);
	}
	return acc;
}

float hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash31(i), hash31(i + vec3(1,0,0)), f.x),
		mix(hash31(i + vec3(0,1,0)), hash31(i + vec3(1,1,0)), f.x), f.y);
	float b = mix(mix(hash31(i + vec3(0,0,1)), hash31(i + vec3(1,0,1)), f.x),
		mix(hash31(i + vec3(0,1,1)), hash31(i + vec3(1,1,1)), f.x), f.y);
	return mix(a, b, f.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.55;
	for (int i = 0; i < 3; i++) {
		v += vnoise3(p) * a;
		p = p * 2.03 + vec3(13.0, 7.0, 11.0);
		a *= 0.5;
	}
	return v;
}

void fragment() {
	vec3 world_frag = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(world_frag - ro);
	vec3 inv = 1.0 / rd;
	vec3 t0 = (box_min - ro) * inv;
	vec3 t1 = (box_max - ro) * inv;
	vec3 tmin = min(t0, t1);
	vec3 tmax = max(t0, t1);
	float enter = max(max(tmin.x, tmin.y), tmin.z);
	float exit = min(min(tmax.x, tmax.y), tmax.z);
	enter = max(enter, 0.0);
	if (exit <= enter) {
		discard;
	}

	const int STEPS = 72;
	float dt = (exit - enter) / float(STEPS);
	vec3 size = box_max - box_min;
	vec3 accum = vec3(0.0);
	float trans = 1.0;

	for (int i = 0; i < STEPS; i++) {
		vec3 p = ro + rd * (enter + (float(i) + 0.5) * dt);
		vec3 uvw = (p - box_min) / size;
		// Domain warp gives the reference's larger, sheet-like licks.
		vec3 warp = vec3(
			fbm3(vec3(p.x * 4.0 + 2.0, p.y * 2.4 - TIME * 1.4, p.z * 4.0)) - 0.5,
			fbm3(vec3(p.x * 3.0, p.y * 1.8 - TIME * 1.2, p.z * 3.0)) - 0.5,
			fbm3(vec3(p.x * 4.0, p.y * 2.2 - TIME * 1.3, p.z * 4.0 + 9.0)) - 0.5) * 0.030;
		vec3 sample_uvw = clamp(uvw + warp, vec3(0.0), vec3(1.0));
		sample_uvw.xz = (sample_uvw.xz - 0.5) / spread + 0.5;
		vec4 s = sample_fire_cubic(clamp(sample_uvw, vec3(0.0), vec3(1.0)));
		vec4 products = texture(fire_s2, uvw);
		float product_smoke = clamp(products.r, 0.0, 1.0)
			* smoothstep(0.30, 0.70, uvw.y) * 0.90;
		float heat = clamp(s.r, 0.0, 1.0);
		float soot = clamp(s.g, 0.0, 1.0);
		float fuel = clamp(s.b, 0.0, 1.0);
		float age = clamp(s.a, 0.0, 8.0);
		float density = soot * 1.0 + fuel * 0.08;
		// 閸︺劋缍嬬粔顖炲櫚閺嶇兘鍣烽崘宥呭綌娑撯偓鐏炲倻绮忛懞鍌涚濞翠緤绱濋獮璺轰粵闂冨牆鈧厧瀵查敍灞炬寗閸戣櫣浼€閼稿矁鈧奔绗夐弰顖氶挬濠婃垼澹婇崸妞尖偓?
		float detail = fbm3(vec3(p.x * 5.5, p.y * 3.0 - TIME * 2.1, p.z * 5.5));
		float fine = fbm3(vec3(p.x * 13.0 + 4.0, p.y * 8.0 - TIME * 3.4, p.z * 13.0));
		density *= mix(0.10, 1.35, detail) * mix(0.35, 1.15, fine);
		density = smoothstep(0.010, 0.20, density);
		if (density < 0.002 || heat < 0.01) {
			continue;
		}
		vec3 color = texture(blackbody_lut, vec2(heat, 0.75)).rgb;
		// Young gas (age < ~0.6s) carries the blue CH*/C2* root; older soot is orange.
		float blue = exp(-age * 2.5) * (1.0 - smoothstep(0.05, 0.28, density)) * 0.55;
		float smoke = max(smoothstep(0.8, 3.2, age) * (1.0 - smoothstep(0.35, 0.85, heat)),
			product_smoke * 0.55);
		float core = smoothstep(0.58, 0.92, heat) * (1.0 - smoothstep(0.15, 0.55, age));
		vec3 emission = color * density * 3.4 * intensity
			+ vec3(1.0, 0.86, 0.62) * core * density * 2.2
			+ vec3(0.03, 0.18, 1.0) * blue
			+ vec3(0.12, 0.075, 0.045) * smoke * 0.65;
		float sigma = density * 5.0 + smoke * 1.3;
		float a = 1.0 - exp(-sigma * dt);
		accum += emission * a * trans;
		trans *= 1.0 - a;
		if (trans < 0.01) {
			break;
		}
	}
	ALBEDO = accum;
	ALPHA = clamp(length(accum) * 2.5, 0.0, 1.0);
}


