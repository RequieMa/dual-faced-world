# GPU Compute 火焰 Demo

v2（`demo_fire_compute2.tscn`）已经加入 velocity / divergence / 10 次 Jacobi pressure / projection pass；
v1 保留作为对照。

这是一个独立于主游戏的 RenderingDevice compute 火焰原型：

```bash
godot --path . --scene scenes/demo_fire_compute.tscn
```

## 架构

- `shaders/fire_compute.glsl`：64³ 的 RGBA16F state 纹理
  - r = 温度 / 2000
  - g = soot
  - b = fuel
  - a = 热释放
- 每个 cell 做半拉格朗日采样、湍流速度、源区注入、混合燃烧、冷却/耗散。
- `shaders/fire_compute_volume.gdshader`：世界空间 box 内 72 步 raymarch，
  采样 state 纹理，用黑体 LUT 和 soot 吸收/发射渲染。
- `scripts/demos/fire_compute_demo.gd`：
  - 主 RenderingDevice 创建 Texture3D，local RenderingDevice 用
    `texture_create_from_extension` 共享同一 Vulkan 纹理；
  - compute 在 local device 上 submit/sync；
  - volume 用 `Texture3DRD` 贴到材质。

## 当前效果与限制

当前可以稳定显示一个 GPU compute 火焰，但还**不是**参考项目的真实火焰：

- 没有完整压力 Poisson 求解；
- 网格只有 64³，速度场是简化湍流；
- 没有参考里的原木/煤床 SDF、烟雾散射、火花、镜头/DOF；
- 体积 shader 只有 72 步，火焰形态仍偏柱状。

这一步确认了 Godot 的 compute + shared Texture3D + volume raymarch 管线可以跑通，
后续要继续在这个 demo 上补压力、soot 氧化、更多火焰细节和场景材质。
