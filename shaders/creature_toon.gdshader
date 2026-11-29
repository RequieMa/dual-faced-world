shader_type spatial;
// 顶点色卡通材质：把方向光的 NdotL 量化成三档，对齐参考 3d(1).html 里那张
// 3x1 灰度 gradientMap（105/170/225）的 Toon 阶梯；描边由 anime_outline.gdshader
// 作为 next_pass 完成。
//
// 用 cull_disabled：翼膜/耳是薄片，必须两面可见；闭合网格的背面被深度挡住，
// 多出来的像素代价可以忽略，换来所有部件共用同一份材质。
render_mode cull_disabled;

uniform vec3 tint : source_color = vec3(1.0);
uniform float band_low : hint_range(0.0, 1.0) = 0.42;
uniform float band_mid : hint_range(0.0, 1.0) = 0.68;
uniform float split_low : hint_range(0.0, 1.0) = 0.30;
uniform float split_high : hint_range(0.0, 1.0) = 0.64;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.0;
// 薄片（翼膜/耳）用：两侧用同一套阶梯，不依赖引擎是否给背面翻转法线。
uniform bool two_sided = false;

// 顶点色必须自己插值到 fragment（部分管线里 fragment 的 COLOR 不可靠）。
varying vec4 vertex_tint;

void vertex() {
	vertex_tint = COLOR;
}

void fragment() {
	vec3 base = vertex_tint.rgb * tint;
	ALBEDO = base;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), VIEW), 0.0, 1.0), 3.0) * rim_strength;
	EMISSION += base * rim;
}

void light() {
	// 三档阶梯：低/中/高，直接用 ndl 分段，保留引擎阴影（ATTENUATION 已含 shadow）。
	float ndl = dot(normalize(NORMAL), normalize(LIGHT));
	if (two_sided) {
		ndl = abs(ndl);
	}
	float tone = ndl > split_high ? 1.0 : (ndl > split_low ? band_mid : band_low);
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * tone / PI;
}
