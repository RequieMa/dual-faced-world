shader_type spatial;
// Procedural campfire surfaces: charred logs with glowing alligator cracks, coal bed, ring stones,
// ash/scorched-forest floor. Lit by the 8 fire lights extracted from the volume (no hand-placed lights).
// kind: 0 = wood/log, 1 = coal chunk, 2 = stone, 3 = ground (incl. the glowing bed base).

render_mode unshaded, cull_back, depth_draw_opaque;

uniform int kind = 0;
uniform vec4 fire_light_pos[8];
uniform vec4 fire_light_col[8];
uniform sampler2D blackbody_lut : filter_nearest, repeat_disable;
uniform vec2 bb_range = vec2(400.0, 3000.0);
uniform float bb_n = 256.0;
uniform float time = 0.0;
uniform float fire_k = 1.0;
uniform float emit_k = 1.0;
uniform float ambient = 0.02;
uniform sampler3D shadow_tex : filter_linear, repeat_disable;
uniform vec3 shadow_min = vec3(-0.6, 0.0, -0.6);
uniform vec3 shadow_size = vec3(1.2, 1.8, 1.2);
uniform float shadow_k = 2.0;
uniform vec4 bed_params = vec4(0.0, 0.05, 0.33, 0.0);   // x: unused, y: bed top, z: bed radius

varying vec3 world_pos;
varying vec3 world_normal;
varying vec3 local_pos;

vec3 bb_sample(float T, int row) {
	float x = clamp((T - bb_range.x) / (bb_range.y - bb_range.x), 0.0, 1.0) * (bb_n - 1.0);
	int i = int(floor(x));
	float f = fract(x);
	vec3 a = texelFetch(blackbody_lut, ivec2(i, row), 0).rgb;
	vec3 b = texelFetch(blackbody_lut, ivec2(min(i + 1, int(bb_n) - 1), row), 0).rgb;
	return mix(a, b, f);
}

float hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x),
		mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x),
		mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += vnoise(p) * a;
		p = p * 2.03 + vec3(13.1, 7.3, 11.7);
		a *= 0.5;
	}
	return v;
}

float fire_occlusion(vec3 p, vec3 l, float dist) {
	float occ = 0.0;
	for (int k = 1; k <= 4; k++) {
		vec3 q = p + l * (dist * float(k) / 5.0);
		vec3 g = (q - shadow_min) / shadow_size;
		if (any(lessThan(g, vec3(0.0))) || any(greaterThan(g, vec3(1.0)))) {
			continue;
		}
		occ += max(texture(shadow_tex, g).z, 0.0);
	}
	return exp(-occ * shadow_k);
}

vec3 fire_irradiance(vec3 p, vec3 n) {
	vec3 sum = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		vec4 lp = fire_light_pos[i];
		if (lp.w <= 0.0) {
			continue;
		}
		vec3 toL = lp.xyz - p;
		float d2 = dot(toL, toL) + fire_light_col[i].w * 0.6 + 0.006;
		vec3 l = toL * inversesqrt(d2);
		float ndl = max(dot(n, l), 0.0);
		sum += fire_light_col[i].rgb * ndl / d2 * fire_occlusion(p, l, sqrt(d2));
	}
	return sum;
}

// alligator char cracks: warped 3D lattice, thin glowing floors
float crack_field(vec3 p, float scale, float width) {
	vec3 q = p * scale + vec3(fbm3(p * 7.0), fbm3(p * 7.0 + 3.1), fbm3(p * 7.0 + 7.7)) * 1.4;
	vec3 f = abs(fract(q) - 0.5);
	float d = min(min(f.x, f.y), f.z);
	float mask = 1.0 - smoothstep(0.0, width, d);
	return mask;
}

void vertex() {
	local_pos = VERTEX;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wp = world_pos;
	vec3 n = normalize(world_normal);
	vec3 lp = local_pos;
	float r = length(wp.xz);
	float n1 = fbm3(wp * 9.0);
	float n2 = vnoise(wp * 47.0);
	vec3 albedo = vec3(0.1);
	vec3 emission = vec3(0.0);

	if (kind == 0) {
		// exposed-to-fire amount: proximity + height above the fuel bed
		float heat = 1.0 - smoothstep(0.06, 0.5, r + 0.45 * max(wp.y - 0.22, 0.0));
		float charred = smoothstep(0.10, 0.52, heat + 0.15 * (n1 - 0.5));
		vec3 bark = mix(vec3(0.055, 0.042, 0.030), vec3(0.10, 0.072, 0.045), n1);
		vec3 wood = vec3(0.40, 0.29, 0.16) * (0.75 + 0.5 * n2);
		vec3 char = vec3(0.022, 0.020, 0.020) * (0.7 + 0.6 * n2);
		albedo = mix(mix(wood, bark, 0.65), char, charred);
		// alligator cracks (slightly larger cells on the thicker base logs)
		float cw = 0.045 + 0.03 * (1.0 - charred);
		float crack = crack_field(lp * 1.0 + vec3(0.0, wp.y, 0.0), 14.0, cw);
		float ash = smoothstep(0.55, 0.95, n.y) * smoothstep(0.45, 0.9, heat) * smoothstep(0.4, 0.7, n1);
		albedo = mix(albedo, vec3(0.34, 0.33, 0.32), ash * 0.75);
		albedo *= 1.0 - 0.6 * crack * charred * (1.0 - ash);
		// crack floors glow: temperature rises with exposure and breathes slowly
		float fl = 0.85 + 0.15 * sin(time * (2.0 + 3.0 * n2) + n1 * 20.0);
		float T = 880.0 + 320.0 * heat * fl;
		float glow = crack * charred * (1.0 - ash) * smoothstep(0.35, 0.75, heat);
		emission += bb_sample(T, 0) * glow * 0.8 * emit_k;
		// a few glowing ember flecks on the hottest faces
		float fleck = smoothstep(0.72, 0.8, vnoise(lp * 130.0)) * smoothstep(0.6, 0.95, heat);
		emission += bb_sample(760.0 + 260.0 * heat, 0) * fleck * 0.8 * emit_k;
	} else if (kind == 1) {
		// coal chunks: dark crust, glowing in fissures and on undersides, temperature follows the bed
		float depth = clamp((0.06 - wp.y) / 0.06, 0.0, 1.0);
		float fis = crack_field(lp, 38.0, 0.05);
		float bed = 1.0 - smoothstep(0.05, 0.42, r);
		float T = 930.0 + 210.0 * bed + 120.0 * depth + 60.0 * (n1 - 0.5) + 200.0 * fis;
		T *= 0.92 + 0.12 * sin(time * 1.7 + n2 * 30.0);
		float glow = (0.35 + 0.65 * fis) * smoothstep(0.0, 0.55, bed);
		albedo = vec3(0.030, 0.028, 0.028) * (0.8 + 0.4 * n2);
		emission += bb_sample(T, 0) * glow * 2.6 * emit_k;
	} else if (kind == 2) {
		// ring stones: granite-ish, mottled, soot-darkened on the fire side
		vec3 base = vec3(0.15, 0.145, 0.14) * (0.6 + 0.6 * n1);
		float toFire = max(dot(normalize(vec3(-wp.x, 0.0, -wp.z)), n), 0.0);
		float soot = smoothstep(-0.1, 0.6, toFire) * smoothstep(0.55, 0.75, r - 0.35);
		albedo = mix(base, vec3(0.02, 0.018, 0.016), soot * 0.85);
		float damp = 1.0 - smoothstep(0.0, 0.04, wp.y);
		albedo *= 1.0 - 0.35 * damp;
	} else {
		// forest floor -> ash disc -> charcoal bed base
		float ang = atan(wp.z, wp.x);
		float edge = 0.46 + 0.07 * fbm3(wp * 3.0) + 0.02 * n2;
		float ash = 1.0 - smoothstep(edge - 0.06, edge + 0.05, r);
		float bedMask = 1.0 - smoothstep(0.30, 0.40, r);
		vec3 soil = vec3(0.070, 0.052, 0.038) * (0.65 + 0.55 * n1);
		vec3 ashC = vec3(0.21, 0.205, 0.20) * (0.75 + 0.4 * n2);
		vec3 charC = vec3(0.030, 0.028, 0.027) * (0.8 + 0.4 * n2);
		albedo = mix(mix(soil, ashC, ash), charC, bedMask * 0.85);
		// scorched ring outside the ash
		albedo *= 1.0 - 0.45 * (1.0 - smoothstep(0.45, 0.75, r)) * (1.0 - ash);
		// the coal-bed base glows between the chunks
		float fines = vnoise(wp * 160.0);
		float T = 880.0 + 240.0 * (1.0 - r / 0.36) + 160.0 * smoothstep(0.4, 0.75, fines);
		T *= 0.94 + 0.1 * sin(time * 1.3 + n2 * 25.0);
		float hot = smoothstep(0.55, 0.85, fines) * bedMask;
		emission += bb_sample(T, 0) * hot * 0.9 * emit_k;
	}

	vec3 irr = fire_irradiance(wp, n) * fire_k;
	// one bounce from the fire-lit ground the face is looking at (reference groundBounce)
	vec2 nxz = n.xz / max(length(n.xz), 1e-4);
	vec2 toF = -wp.xz / max(length(wp.xz), 1e-4);
	float gvis = mix(0.3, 1.0, clamp(0.5 + 0.8 * dot(nxz, toF), 0.0, 1.0));
	vec3 bounce = fire_irradiance(vec3(wp.x + nxz.x * 0.22, 0.03, wp.z + nxz.y * 0.22), vec3(0.0, 1.0, 0.0))
		* fire_k * gvis * 0.3 * (1.0 - clamp(n.y, 0.0, 1.0));
	irr += bounce;
	// cheap contact AO: undersides and anything close to the ground/ash get less fire light
	float ao = 1.0;
	if (kind != 3) {
		ao *= mix(0.55, 1.0, smoothstep(-0.25, 0.7, n.y));
		ao *= 0.65 + 0.35 * smoothstep(0.0, 0.10, wp.y);
		ao *= 1.0 - 0.25 * (1.0 - smoothstep(0.0, 0.06, length(wp.xz)));
	}
	vec3 amb = albedo * ambient;
	ALBEDO = (albedo * (irr / PI) + amb) * ao + emission;
}
