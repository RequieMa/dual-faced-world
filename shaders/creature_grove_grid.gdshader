shader_type spatial;
// 小树林空地的网格线：叠在地面之上的一层半透明贴花，按世界坐标画抗锯齿网格。
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;

uniform vec4 line_color : source_color = vec4(0.71, 0.63, 0.52, 0.45);
uniform float cell_size = 0.5;
uniform float line_power : hint_range(1.0, 8.0) = 1.6;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 coord = world_pos.xz / cell_size;
	vec2 deriv = max(fwidth(coord), vec2(0.0001));
	vec2 grid = abs(fract(coord - 0.5) - 0.5) / deriv;
	float line = 1.0 - min(min(grid.x, grid.y), 1.0);
	line = pow(clamp(line, 0.0, 1.0), line_power);
	ALBEDO = line_color.rgb;
	ALPHA = line * line_color.a;
}
