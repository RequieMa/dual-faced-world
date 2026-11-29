# 火焰蔓延模型

原来的火场用 `radius += dt * 0.1` 做圆形扩张，这不合理。现在改成 **2D 火线网格 + 3D 火场注入**：

## 空间

- 48×48 的火线网格覆盖舞台范围；
- 每个格子有燃料值（0.45–1.0 随机）；
- 火从 `SOURCE` 格子开始；
- 只向 8 邻域蔓延，因此形状由已燃烧格子和燃料决定，不是圆形。

## 时间与方向

每个时间步：

```text
p(点燃) = 1 - exp(-rate * dt)
rate = (0.10 + 1.15 * max(0, dir·wind)^2) * fuel
```

- 顺风方向 `dir·wind` 大，火头快；
- 侧翼较慢；
- 逆风尾部最慢；
- 风向随时间轻微摆动；
- 随机项让边界不规则。

这接近真实火场常用的“椭圆火头”概念：火头快、侧翼慢、尾部最慢；当前实现是低复杂度 CA 版本，不是完整 Rothermel 物理模型。

参考：

- [Wildfire spread / elliptical fire growth](https://zenodo.org/records/18353068)
- [Cellular automata wildfire spread](https://www.sciencedirect.com/science/article/pii/S1574954126003353)
- [Rothermel rate-of-spread model overview](https://efiling.energysafety.ca.gov/eFiling/Getfile.aspx?fileid=54047&shareable=true)

## 现在的表现

- 活跃火线 `state=1`，燃烧 7 秒后变成烧过区域 `state=2`；
- 活跃/烧过格子都会持续威胁 NPC、玩家和摄像机；
- 火焰禁区直接使用火线遮罩纹理，所以红色区域是不规则的；
- 3D 温度/烟尘场只在火线格子上方注入，不再只围绕一个圆形源。

红色禁区不是碰撞墙：玩家和 NPC 都可以进入，但最多停留 5 秒；
超时后玩家被灼伤退回安全区，NPC 被强制撤离到安全点。

验证：

```bash
godot --headless --path . --script tests/test_fire_spread.gd
```
