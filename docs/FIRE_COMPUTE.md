# 程序化火焰（procedural-fire 参考复刻）

参考：`external-assets/_work/procedural-fire-reference/`（WebGPU 版，`src/sim.js` + `src/renderer.js`）。
本目录是它在 Godot 4 / RenderingDevice 上的**重写版**：旧的两套 `demo_fire_compute*`（domain-warp + 玩具湍流 + 非 Poisson 压力）已整体删除，不保留兼容层。

## 运行

```sh
godot --path . scenes/demo_fire_reference.tscn
```

- 左键拖拽环绕，滚轮缩放，`Space` 暂停，`S` 木柴移位（burst + 火花），`P` 松脂爆响，`G` 阵风。
- 需要真实渲染器（Forward+/Vulkan）；`--headless` 下没有 RenderingDevice，脚本会直接报错退出。

## 模块

| 文件 | 作用 |
| --- | --- |
| `scripts/fire/fire_color.gd` | Planck 谱 × CIE 1931 积分 → XYZ → 线性 sRGB，Bradford 白平衡；2 行 LUT（黑体 / 碳烟 λ^-1.39） |
| `scripts/fire/fire_layout.gd` | 种子化营火布局（2 底木 + 5 架木 + 1 炭块 + 14 块石圈），与参考 `src/scene.js` 同参数 |
| `scripts/fire/fire_sim.gd` | 求解器编排：本地 RenderingDevice compute、纹理共享、灯光回读、Q/soot 统计 |
| `shaders/fire/*.glsl` | 16 个 compute pass（见下） |
| `shaders/fire/fire_volume.gdshader` | 体积光线步进 + 深度裁剪合成 |
| `shaders/fire/fire_surface.gdshader` | 程序化木/炭/石/地面材质 + 8 个火光光源 |
| `shaders/fire/fire_spark.gdshader` | 黑体着色、按屏幕速度拉伸的火星拖尾（取共享粒子纹理；渲染链路调试中） |
| `shaders/fire/fire_slice.gdshader` | 调试切片（T/soot/q 热图） |
| `scripts/demos/fire_reference_demo.gd` | 场景搭建、相机、火光数组、火星、截图/调试入口 |

## 每个 substep（= 1/90 s）

```
geo(仅首帧或木柴移动) → adv1 → adv2 → curl → forces → sharpen → div
→ 2× multigrid V-cycle → project → lights
```

| pass | 算法 |
| --- | --- |
| `geo` | 由原木 capsule SDF 烘焙热解带 / 煤床 / 固体掩码 |
| `adv1` | 半拉格朗日前推（RK2 回溯），开放边界外补环境风 |
| `adv2` | MacCormack 反向修正 + Selle 2008 min/max 限幅 |
| `curl` | 中心差分涡量，`.w` 存模长 |
| `forces` | 热解源（静态 anchor + 3-5 s 噪声脉动）、煤床 CO、burst；混合限制燃烧（`min(fuel, o/rs)`、`kMix=30`）；年龄门控碳烟（15-50 ms）+ 氧化；碳烟辐射冷却；浮力 26.8·ΔT/1000；涡量约束；上移演化 curl 噪声；热气体粘性；层流火根；海绵/顶部边界 |
| `sharpen` | `[1 4 1]/6` 反卷积预滤波（8 点 B 样条重建更接近插值） |
| `div` | ∇·u − φ（φ = 0.7·q/T，来自热释放） |
| `smooth/restrict/prolong` | 红黑 Gauss-Seidel、残差限制、带镜像边界的延拓；侧面/顶 Dirichlet（p=0，开放卷吸），地面 Neumann |
| `project` | u ← u − ∇p，固体内速度清零，地面不穿透 |
| `lights` | 8 个高度带：按碳烟发射亮度加权求质心 + 二阶矩，80/150/1500 ms 时间滤波 + 闪烁压缩，写 8 个面光源 |
| `stats/profile` | 物理自检：Q(kW)、平均/最高温、soot 峰值、冷区散度残差；逐高度中心线温度（对照参考 `FIRE.profile()`） |

场编码（与参考一致）：

- `vel`：xyz 速度 + w 目标散度 φ
- `S`：x θ=(T−293)/1000，y fuel，z soot(ppm)，w q/1e4
- `S2`：x products，y gas age(s)，z organic smoke，w CO 比例（煤床 → 不产碳烟 → 蓝焰）
- `air = 1 − fuel − products` 隐式求出

## 标定与实测

`SIM_DEFAULTS` 对齐 `src/sim.js`：`rs=4.7`、`heatOut=7700`、`ignT=550`、`kMix=30`、`expansion=0.7`、`buoyancy=26.8`、`sootForm=25`、`sootOx=30`、`radCool=0.25`、`vortEps=8`、`turbAmp=0.8`。

**但 demo 运行时覆盖了两项**（否则火焰明显偏矮偏碎，见 `docs/FIRE_PARITY.md`）：`buoyancy=40`、`sootForm=28`、`turbAmp=1.1`、`vortEps=9`、`intensity=0.65`。这是经验标定，不是参考默认值。

在 `96×144×96`（1.25 cm 格）、10 s 模拟时实测：

- Q ≈ **57 kW**（参考同场景 73.6 kW @ intensity 1.0）
- 最大垂直速度 ≈ **15.2 m/s**（参考 13.2 m/s）
- soot 峰值 ≈ **2.4 ppm**（参考 1.5 ppm）
- Tmax ≈ **2100 K**（燃烧温度上限与参考一致）
- 冷区平均 |∇·u| ≈ 10 s⁻¹（投影后残差；见 `compute_stats()`）

## 渲染

- 立方体**背面**（`cull_front`）单 fragment/像素，光线从相机出发；用 `hint_depth_texture` 把积分截断在场景深度，再 `bg·Tr + L` 合成（吸收 + 发射都正确）。
- 8 次纹理取样的 cubic B-spline 重建；子体素 curl 细节（两相位交叉淡入）；碳烟边缘 iso 陡化可调。
- 发射：`soot · sootEmit · B_soot(T) · emitK`；蓝色化学发光 ∝ q^1.6；8 光源单次散射（HG）；有机烟。
- 热浪：march 中累积 `max(T−0.05,0)·ds`，用 curl 纹理折射背景 uv（火焰本身不动）。
- 颜色来自 CPU 生成的 Planck/CIE LUT（256×2, RGBA32F），黑体 + 碳烟两行；tonemap 用 Godot **AgX**（参考是自写相机曲线）。
- 场景材质是 `unshaded` 程序化 shader，被体积里提取的 8 个光源照亮 + 一次地面反弹光 + 接触 AO 近似；煤炭、裂纹走同一黑体 LUT；石圈由噪声位移的球面网格生成。

## 调试与截图

- `.dsh/fire-capture/request.txt` 写入 `res://.dsh/fire-shots/auto.png` 后启动，会在 t=10 s 保存 PNG、写 `stats.txt`（Q/soot/profile/材质）、然后退出；内容加 `|debug` 会显示 z=0.5 的 T/soot/q 切片并隐藏体积，加 `|volumeonly` 会用参考默认体积参数、隐藏场景做 A/B 对照。
- 运行时 `FireSim.compute_stats()` / `compute_profile()` 可读回物理量（Q、中心线 T、soot、速度、每行热元胞；不需要改 shader）。

## 性能

- 默认 96×144×96：1.33 M cells，每步 ~45 个 dispatch（2 个 V-cycle），另加 640 步体积 march。
- 低配可把 `RES` 降到 80×120×80、`vcycles=1`；`main` 的 `SIM_DT` 固定 1/90，主循环最多追 2 步/帧。
