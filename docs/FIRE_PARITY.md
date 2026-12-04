# 程序化火焰参考复刻 parity

参考：`external-assets/_work/procedural-fire-reference/`（WebGPU）
复刻：`scenes/demo_fire_reference.tscn`（Godot 4.7 / Forward+ / RenderingDevice）

## 结论

求解器 + 渲染管线级别的重写：三个 3D 场、年龄门控碳烟、混合限制燃烧、MacCormack、完整多重网格投影、体积渲染与 8 个体积火光全部从参考逐函数移植；场景与材质程序化重建。

视觉已经接近，但**仍未达到参考的细密火焰片层**，不要宣称 pixel parity。

## 已对齐

| 参考特性 | 复刻状态 |
| --- | --- |
| 低马赫、常密度投影 + 膨胀源 φ | 有，`expansion=0.7` |
| MacCormack + Selle 限幅 | 有（`adv1/adv2`） |
| 完整多重网格 V-cycle（红黑 GS、restrict、prolong） | 有，4-5 层，2 V-cycle/步 |
| 开放边界（侧/顶 p=0，地面 Neumann） | 有 |
| 混合限制燃烧（燃料/氧/产物，rs=4.7,kMix=30） | 有 |
| 气体年龄 + 15-50 ms 门控碳烟 → 蓝根 | 有（`S2.y`） |
| 碳烟氧化（火尖烧尽） | 有（含 850-1100 K 尾部氧化） |
| 碳烟辐射冷却 + 未燃区卷吸冷却 | 有 |
| 浮力、涡量约束、上移 curl 噪声、热气体粘性、层流火根 | 有（浮力按下方标定调整） |
| 8 个高度带火光提取 + 时间滤波/闪烁压缩 | 有，回读为面光源 |
| 黑体谱 × CIE 1931 → sRGB + Bradford 白平衡 + 碳烟 λ^-1.39 | 有（CPU LUT，256×2） |
| cubic B 样条重建 / 预滤波 sharpen | 有 |
| 体积：发射/吸收/单次散射/有机烟/深度裁剪合成 | 有 |
| 热浪（heat haze） | 有：march 里累积 haze，按 curl 噪声折射背景 uv |
| 场景一次地面反弹光 | 有（`fire_surface` 的 bounce 项） |
| 接触 AO 近似 | 有（底面/近地/火心附近压暗非发光项） |
| 碳烟软阴影 | 有（沿火光方向 4 步采样 soot 做遮挡） |
| 程序化营火布局（同 seed 同 8 根木、14 块石） | 有 |
| 石形不规则（顶点噪声位移） | 有 |
| 物理自检（Q、中心线温度、soot 峰值、速度/散度） | 有（`stats/profile`） |
| 火花 GPU 更新（速度场采样、Stokes 拖拽、curl、燃烧寿命） | 有（`fire_particle.gdshader` 逐粒子推进） |
| 程序化篝火音频（光强驱动） | 有（brown noise 底噪 + 随机爆裂，音量随火光强度） |

## 关键标定（与参考的差异）

参考默认 `buoyancy=26.8`（β=0.8），但同样热释放下参考实测中心线速度可达 ~13 m/s，而本移植在该值下只有 ~6 m/s（火焰偏矮、偏碎）。把 `buoyancy` 提到 **40**、`sootForm` 设 **28**、`turbAmp` 提到 **1.1**、`vortEps` 设 **9**、渲染预滤波 sharpen 提到 **0.7**、`intensity` 设 **0.65** 后：

| 量 | 参考（intensity 1.0, 10 s） | 复刻（intensity 0.65, 10 s） |
| --- | --- | --- |
| 热释放 Q | 73.6 kW | 63.5 kW |
| 最大垂直速度 | 13.2 m/s | 14.5 m/s |
| soot 峰值 | 1.53 ppm | ~2.2 ppm |
| 每行热元胞（y≈0.26 m） | ~307 | ~360 |

降低 `sootForm` 并提高湍流/锐化后，火焰片层比之前的“团块”形态更细、更高，热释放和速度都更接近参考。剩余差异主要在**片层的细密程度与高温核心的白热程度**。

这些是**经验标定**，不是参考默认值；如需严格物理口径，把 `buoyancy` 改回 26.8 会得到更矮更碎的火焰。原因仍未完全定位（怀疑源项附近的数值混合/湍流强度），已记录在“已知差距”。

## 已知差距（未完成）

1. **细密火焰片层**：参考有大量 cm 级垂直条纹与连续薄片；复刻的火舌更大块、条纹更粗。渲染参数已对齐过（soot_abs/emit/exposure/volume 参数都试到参考值），仍是形态差异。
2. **tonemap**：已改为离屏 HDR（`SubViewport(use_hdr_2d)`）+ 自写相机 pass：曝光 → ACES 式肩部 → 阴影提亮 → 高光通道串扰 → 高光去饱和（压向白热）→ 略暖白平衡 → cos⁴ 暗角 → 胶片颗粒；与参考的 per-channel knee 曲线不完全相同，但亮核已压向白色。
3. **场景**：mesh + 程序化 shader，不是参考的 SDF 光线步进；没有 SDF 软阴影/环境光遮蔽，煤块碎裂/树皮毫米级细节弱于参考。
4. **火花已逐粒子流场推进，但拖尾还偏直线**：`shader_type particles` 的 process 每帧采样共享速度纹理，做 Stokes 响应、重力、box 外羽流延拓、温度冷却与沿速度的拉伸；已可见为上升的短拖尾。仍缺少参考的严格能量守恒/运动模糊与更细的尺寸分布。
5. **音频**：已有程序化篝火音频（brown noise + crackle，音量随提取的光强变化），但没有参考的分频段/空间化细节。
6. 参考的远景树/星空/镜头 DOF/运动模糊（离线渲染链）不在本 demo 范围内。

## 证据

- 场景：`scenes/demo_fire_reference.tscn`
- 门禁：`tests/test_fire_reference.gd`（101 checks）
- 参考同机位：`external-assets/_work/procedural-fire-reference/out/shots/compare/ref_view_085.png`
- 复刻最新截图（本地、未入库）：`.dsh/fire-shots/final6.png`
- 物理读数：`.dsh/fire-shots/stats.txt`（Q/soot/profile/速度，运行时生成）

## 已删除的旧复刻

`demo_fire_compute.tscn` / `demo_fire_compute2.tscn`、`shaders/fire_sim.glsl`、`fire_compute_volume.gdshader` 等：靠 domain warp 伪造火焰片、sin 叠湍流、假压力、无氧场/年龄门控碳烟/体积火光。
