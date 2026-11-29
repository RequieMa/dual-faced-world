shader_type spatial;
// Volumetric fire ray-marcher: Kirchhoff soot radiance kappa*B(T) from the tabulated blackbody
// (soot row), blue chemiluminescence from the heat-release field, single scattering of the
// extracted fire lights, organic smoke, cubic B-spline reconstruction and depth-clipped
// compositing against the scene. Port of src/renderer.js pVolume + pComposite.

render_mode unshaded, blend_mix, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled;

uniform sampler3D state_tex : filter_linear, repeat_disable;
uniform sampler3D s2_tex : filter_linear, repeat_disable;
uniform sampler3D curl_tex : filter_linear, repeat_enable;
uniform sampler2D blackbody_lut : filter_nearest, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;

uniform vec3 box_min = vec3(-0.6, 0.0, -0.6);
uniform vec3 box_max = vec3(0.6, 1.8, 0.6);
uniform vec3 grid = vec3(80.0, 120.0, 80.0);
uniform vec4 light_pos[8];
uniform vec4 light_col[8];
uniform float time = 0.0;
uniform float step_mul = 0.7;
uniform float soot_abs = 4.0;
uniform float soot_emit = 10.0;
uniform float emit_k = 4.0;
uniform float blue_k = 0.05;
uniform float smoke_scat = 0.02;
uniform float smoke_g = 0.5;
uniform float detail_amt = 0.6;
uniform float detail_freq = 2.2;
uniform float detail_speed = 0.9;
uniform float emit_temp_lo = 900.0;
uniform float exposure = 1.0;
uniform float soot_edge = 0.0;
uniform vec2 bb_range = vec2(400.0, 3000.0);
uniform float bb_n = 256.0;
uniform float flame_sharp = 0.0;
uniform int max_steps = 640;
uniform float haze_k = 1.0;

vec3 bb_row(float T, int row) {
	float x = clamp((T - bb_range.x) / (bb_range.y - bb_range.x), 0.0, 1.0) * (bb_n - 1.0);
	int i = int(floor(x));
	float f = fract(x);
	vec3 a = texelFetch(blackbody_lut, ivec2(i, row), 0).rgb;
	vec3 b = texelFetch(blackbody_lut, ivec2(min(i + 1, int(bb_n) - 1), row), 0).rgb;
	return mix(a, b, f);
}

// Cubic B-spline reconstruction from 8 trilinear fetches (Sigg & Hadwiger 2005), on the
// prefiltered flame field: removes the faceted trilinear "brick" look.
vec4 sample_cubic(vec3 g, vec3 dims) {
	vec3 c = g - 0.5;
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
	vec3 h0 = (i - 0.5 + w1 / max(g0, vec3(1e-4))) / dims;
	vec3 h1 = (i + 1.5 + w3 / max(g1, vec3(1e-4))) / dims;
	vec4 acc = vec4(0.0);
	for (int k = 0; k < 8; k++) {
		bvec3 o = bvec3((k & 1) != 0, (k & 2) != 0, (k & 4) != 0);
		vec3 p = mix(h0, h1, vec3(o));
		vec3 w = mix(g0, g1, vec3(o));
		acc += texture(state_tex, clamp(p, vec3(0.0), vec3(1.0))) * (w.x * w.y * w.z);
	}
	return acc;
}

vec2 ign(vec2 px, float frame) {
	vec2 p = px + 5.588238 * mod(frame, 64.0);
	return vec2(fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))));
}

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * PI * pow(1.0 + g2 - 2.0 * g * c, 1.5));
}

float scene_linear_depth(vec2 uv, mat4 inv_projection) {
	float d = texture(depth_tex, uv).x;
	vec3 ndc = vec3(uv * 2.0 - 1.0, d);
	vec4 view = inv_projection * vec4(ndc, 1.0);
	view.xyz /= view.w;
	return -view.z;
}

void fragment() {
	vec3 world_frag = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(world_frag - ro);
	vec2 screen_uv = SCREEN_UV;
	float scene_d = scene_linear_depth(screen_uv, INV_PROJECTION_MATRIX);

	vec3 inv = 1.0 / rd;
	vec3 t0 = (box_min - ro) * inv;
	vec3 t1 = (box_max - ro) * inv;
	vec3 tmin = min(t0, t1);
	vec3 tmax = max(t0, t1);
	float enter = max(max(tmin.x, tmin.y), tmin.z);
	float exit_t = min(min(tmax.x, tmax.y), tmax.z);
	enter = max(enter, 0.0);
	exit_t = min(exit_t, scene_d);
	if (exit_t <= enter) {
		vec3 bg = texture(screen_tex, screen_uv).rgb;
		ALBEDO = bg;
		ALPHA = 1.0;
	}

	vec3 size = box_max - box_min;
	float dx = size.x / grid.x;
	float ds = dx * step_mul;
	float jit = ign(FRAGCOORD.xy, TIME * 60.0).x;
	float t = enter + ds * jit;
	vec3 L = vec3(0.0);
	float Tr = 1.0;
	float haze = 0.0;
	vec3 dims = grid;

	for (int i = 0; i < 2048; i++) {
		if (i >= max_steps || t > exit_t || Tr < 0.003) {
			break;
		}
		vec3 p = ro + rd * t;
		vec3 g = (p - box_min) / dx;
		// sub-voxel detail: divergence-free (curl) warp of the lookup, rising faster with height,
		// two phases cross-faded (no visible scrolling)
		float mottle = 0.0;
		if (detail_amt > 0.0) {
			float rise = detail_speed * (0.5 + 1.5 * smoothstep(0.0, 1.0, p.y));
			float ph = TIME / 0.7;
			float f0 = fract(ph);
			float f1 = fract(ph + 0.5);
			float w0 = 1.0 - abs(2.0 * f0 - 1.0);
			vec3 o0 = vec3(0.37, 0.0, 0.61) * floor(ph);
			vec3 o1 = vec3(0.71, 0.0, 0.29) * floor(ph + 0.5);
			vec3 q0 = (p - vec3(0.0, rise * f0 * 0.7, 0.0)) * detail_freq * 0.25 + o0;
			vec3 q1 = (p - vec3(0.0, rise * f1 * 0.7, 0.0)) * detail_freq * 0.25 + o1;
			vec4 c0 = texture(curl_tex, q0);
			vec4 c1 = texture(curl_tex, q1);
			vec4 cw = c0 * w0 + c1 * (1.0 - w0);
			g += cw.xyz * (detail_amt * 0.12) * vec3(1.0, 0.6, 1.0);
			mottle = cw.w * 0.08 - 0.6;
		}
		vec4 s = sample_cubic(g, dims);
		// fade towards the open sides/top so the simulation box never shows
		float edge = min(min(g.x, dims.x - g.x), min(g.z, dims.z - g.z));
		float fade = smoothstep(0.02, 0.15, edge * dx) * smoothstep(0.0, 0.4, (dims.y - g.y) * dx);
		s *= fade;
		float T = 293.0 + s.x * 1000.0 + mottle * 60.0 * detail_amt * step(0.3, s.x);
		float soot = s.z;
		// flame-sheet reconstruction: draw the unresolved soot-oxidation front as a steep
		// transfer around an iso-level of the smooth soot field
		if (soot_edge > 0.0) {
			soot *= smoothstep(0.6 * soot_edge, 1.4 * soot_edge, soot);
		}
		float smoke = 0.0;
		if (smoke_scat > 0.0) {
			smoke = texture(s2_tex, g / dims).z * fade;
		}
		if (soot > 1e-4 || s.w > 1e-3 || smoke > 1e-4) {
			float sig_soot = soot * soot_abs;
			float sig_s = sig_soot * 0.015 + smoke * smoke_scat;
			float sig_t = sig_soot + smoke * smoke_scat * 1.1 + 1e-6;
			vec3 e = vec3(0.0);
			if (T > emit_temp_lo) {
				e = soot * soot_emit * bb_row(T, 1) * emit_k;
			}
			// blue chemiluminescence (CH*/C2*) where soot has not formed yet
			e += vec3(0.15, 0.3, 1.0) * pow(s.w, 1.6) * (blue_k / 3.0) * exp(-soot * 2.0);
			// single scattering of the extracted fire lights
			vec3 ins = vec3(0.0);
			if (sig_s * Tr > 1e-6) {
				for (int k = 0; k < 8; k++) {
					vec4 lp = light_pos[k];
					if (lp.w <= 0.0) {
						continue;
					}
					vec3 toL = lp.xyz - p;
					float r2 = dot(toL, toL) + light_col[k].w * 0.6 + 0.004;
					ins += light_col[k].rgb * hg(dot(rd, toL * inversesqrt(r2)), smoke_g) / r2;
				}
				ins *= sig_s;
			}
			float a = exp(-sig_t * ds);
			float w = (sig_t * ds < 1e-4) ? ds : (1.0 - a) / sig_t;
			L += Tr * (e + ins) * w;
			Tr *= a;
		}
		t += ds;
		haze += max(s.x - 0.05, 0.0) * ds;
	}
	L *= exposure;
	// heat haze: hot air refracts what is *behind* it; the flames themselves stay put
	vec2 bg_uv = screen_uv;
	if (haze_k > 0.0 && haze > 1e-4) {
		vec2 n = texture(curl_tex, vec3(screen_uv * vec2(2.0, 3.0), TIME * 0.04)).xy - 0.5;
		float amp = clamp(haze, 0.0, 0.7) * haze_k * 0.0035;
		bg_uv += n * amp * vec2(0.7, 1.0);
		bg_uv = clamp(bg_uv, vec2(0.001), vec2(0.999));
	}
	vec3 bg = texture(screen_tex, bg_uv).rgb;
	ALBEDO = bg * Tr + L;
	ALPHA = 1.0;
}
