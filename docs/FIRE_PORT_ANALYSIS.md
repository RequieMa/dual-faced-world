# procedural-fire → Godot 复刻分析

参考：`external-assets/_work/procedural-fire-reference/`

## 1. 参考逻辑

### 模拟（`src/sim.js`）

参考是 GPU 上运行的低马赫数欧拉燃烧求解，不是单个火焰 shader。

每帧顺序：

1. `pGeo`：根据原木/煤床几何生成 `band / bed / solid / dmin` 几何场；
2. `pAdv1` + `pAdv2`：MacCormack 平流，推进 velocity、S、S2；
3. `pCurl`：计算 curl；
4. `pForces`：源区注入、浮力、vorticity confinement、curl-noise 湍流、燃烧、soot 生成/氧化、冷却、边界；
5. `pDiv`：速度散度；
6. 多重网格 V-cycle：restrict / smooth / prolong，解压力 Poisson；
7. `pProject`：压力投影，得到无散速度。

场：

- `vel`：xyz 速度 + 目标散度；
- `S`：温度（相对 293K / 1000）、fuel、soot、热释放率；
- `S2`：燃烧产物、gas age、smoke、CO fuel fraction；
- `pressure`、`divergence`、`curl`、`geo`。

物理参数是米/秒/开尔文：参考火焰约 50–60kW，默认网格 80×120×80，real-time 也远高于当前 64³。

### 渲染（`renderer.js` + `blackbody.js`）

参考不是 billboard：

- 从相机向体积盒 ray-march；
- 用 3D S 纹理 + 3D S2/curl/noise 做体积采样；
- 三次 B-spline 重建 3D 网格；
- 黑体 LUT 同时有 blackbody 与 soot 行；
- soot 发射 `soot * sootEmit * bbSoot(T)`；
- soot 吸收 `sigSoot = soot * sootAbs`；
- blue chemiluminescence 用热释放率 `s.w` 加在最年轻/无 soot 的基部；
- 原木/煤床/石圈是 SDF 场景，带火光反弹；
- 最后有 bloom、tone map、色差、暗角、热浪和镜头。

### 音效

音频由模拟光输出和事件（crackle/pop/gust）驱动，当前 Godot 的音频仍只是简单循环。

## 2. 当前 Godot 状态

`scenes/demo_fire_compute.tscn` + `scripts/demos/fire_compute_demo.gd`：

- local RenderingDevice + 主设备共享 3D Texture；
- 64³ RGBA16F state（温度/soot/fuel/heat）；
- 单一 compute pass：简化平流 + 源注入 + 燃烧 + 耗散；
- volume shader 72 步，黑体 LUT + soot 近似。

**还缺：**

- 独立 velocity 场与压力 Poisson；
- MacCormack 第二 pass；
- 多重网格；
- vorticity confinement / curl noise / geometry band/bed；
- S2 的 age/smoke/CO；
- 三次 B-spline 体积重建；
- 完整 soot 发射/吸收/蓝焰；
- 参考的 SDF 原木/煤床/石头和火光反弹；
- 参考的镜头/tonemap/热浪/烟雾/火花。

## 3. 复刻路线

阶段 A：模拟 parity

1. 增加 velocity/curl/pressure/divergence/geo 纹理；
2. 端口 pAdv1/pAdv2、pCurl；
3. 端口 pForces（先不含 SDF 原木，只保留源区/浮力/燃烧/soot）；
4. 端口 pDiv + 简化压力 Jacobi（先不用多重网格），验证无散；
5. 再加 vcycle。

阶段 B：渲染 parity

1. 端口 S/S2/curl 3D 采样；
2. 三次 B-spline；
3. blackbody/soot LUT 和 soot 发射/吸收；
4. 蓝色基部、smoke；
5. 对齐参考相机、原木/石圈、bloom/tonemap。

阶段 C：场景/集成

1. 固定相机截图与参考并排对比；
2. 记录帧时间/GPU 占用；
3. 主舞台替换前保留 CPU 火焰 fallback。

当前 compute demo 是阶段 A 的起点，不是 completed parity。
