# 蜜袋鼯复刻（参考 3d(1).html）

参考文件：

`E:\Users\86139\xwechat_files\wxid_sclfrdlrth3l11_a7be\msg\file\2026-11\3d(1).html`

这一版是**逐条对照参考重写的**。之前那版静态摆件（`scripts/demos/reference_squirrel.gd`，
一次性生成、圆柱/球体拼装、unshaded 材质、没有骨架）已经删除，不再存在。

## 文件

| 文件 | 作用 |
| --- | --- |
| `scripts/creature/glider_genome.gd` | 参考的 genome：6 套配色 + 身体/头/尾巴/腿/翼膜参数；seed 1 是手调的「奶茶」个体 |
| `scripts/creature/dyn_tube.gd` | 动态管道网格（参考的 `DynTube`）：每帧重扫椭圆截面环，顶点色只烘焙一次 |
| `scripts/creature/glider_creature.gd` | 骨架推进 + 网格重建（参考的 `Glider3`） |
| `scripts/demos/squirrel_demo.gd` | 独立 demo：小树林、卡通材质、轨道相机、鼠标交互、HUD |
| `scenes/demo_squirrel.tscn` | demo 入口 |
| `shaders/creature_toon.gdshader` | 顶点色三阶卡通；描边复用 `shaders/anime_outline.gdshader` 作 next_pass |
| `shaders/creature_grove_grid.gdshader` | 地面网格贴花 |
| `tests/test_glider_creature.gd` | 36 条 headless 断言（genome 复现、骨架、步态、滑翔、IK、翼膜、穿地、demo 结构） |

运行：

```bash
godot --path . --scene scenes/demo_squirrel.tscn
```

鼠标移动＝爬过去，点击远处＝跳起滑翔，拖动＝转视角，滚轮＝缩放，
空格＝骨骼，R＝换一只。

## 与参考的对应关系

参考的每一步都能在 `glider_creature.gd` 里找到同名实现：

1. **身体 + 尾巴是一根管道**：`head + sp[] + tail[]` 串成一条曲线，重采样成 `BODY_RINGS`
   个环 —— 环数和骨骼数解耦，屁股自然过渡到尾根。
2. **脊柱是 3D 跟随链**：每节 `dir = normalize(prev - p)`，超过弯折锥（滑翔时更硬）
   就用叉积轴把方向掰回来，再 `p = prev - dir * L`。身体的前进拖尾完全来自这套约束，
   没有任何物理。
3. **尾巴向目标姿态阻尼松弛**：地面是行波 S 形 + 下垂趋势，空中是高频小摆动，
   静止超过 1.6 秒卷向一侧。
4. **腿 = 落点 + 对角步态 + 解析两骨 IK**：`grp 0/1` 两组对角腿交替迈步，
   空中切成展开姿态（前肢朝前伸、后肢后摊、7Hz 扑动）；IK 用余弦定理求关节，
   pole 向量定弯折平面。
5. **翼膜是 Coons 曲面**：内缘沿体侧、外缘是前后脚连线，两条前后肢二次贝塞尔曲线，
   减去四角双线性项；沿体侧法线叠鼓风（地面下垂、空中鼓胀 + 沿 `u` 传播的行波），
   边界处用 `sin(πu)sin(πv)` 归零；外缘再扫一根深色细管。
6. **头是挤压球**：前部拉出吻部、压扁、按顶点位置着色；耳是参数化叶面（双层，内粉）。
7. **配色、几何、姿态参数**全部来自参考的数值，没有另调。

## 移植时踩到的三个坑（都已在代码注释里标注）

- **绕序**：Godot 的正反面约定与右手螺旋相反（`PlaneMesh` 的三角形法线朝 −Y，而法线存 +Y）。
  所以参考里每个三角形的索引都反着写，否则网格会内外翻。
- **顶点色是线性空间**：genome 里的 hex 是 sRGB，直接塞进 `ARRAY_COLOR` 会整体偏白
  （`tint` 这种 `source_color` uniform 会被引擎转换，顶点色不会）。所有顶点色写入都过
  `Color.srgb_to_linear()`。
- **法线用解析式**：管道的法线直接由椭圆径向 + 半径锥度给出，不每帧
  `computeVertexNormals()`；翼膜用网格中心差分。省下的时间就是每帧全网格重建的预算。

## 校准结果（与 headless Chrome 渲染的参考截图逐像素对照）

| 项 | 参考 | 本复刻 |
| --- | --- | --- |
| 地面像素 | (207,189,161) | (215,194,161) |
| 身体像素 | (228,194,151) | 同色系，略偏亮 |
| 光照结构 | hemi 0.55 + sun 0.75、无 tone mapping | 环境光 0.30 + 太阳 1.0、`TONE_MAPPER_LINEAR` |

## 性能

- 每帧重建：身体 56×16、4 条肢 10×8、2 片翼膜 12×7、2 根描边管 12×5 —— 约 1.4k 顶点。
- `glider_creature.gd` 的 `tick()`（骨架 + 全部网格重建）实测 **0.70 ms/帧**（RTX 3070 Ti，
  60 FPS，106 draw call）。
- 顶点色、索引都是一次性烘焙，每帧只写 `position` / `normal`，然后
  `clear_surfaces() + add_surface_from_arrays()`。

## 已知差异 / 未做完

- 曲线用均匀参数 Catmull-Rom，参考是 centripetal：控制点间距够均匀，肉眼无差；
  若把 `seg_len`/`tail_seg` 拉到差异很大，中段会略微过冲。
- 参考里身体底部会切进地面（`WALK_Y 0.13` < 身体半径），复刻保留了这个行为。
- demo 相机拉到最远（12m）时仍可能钻进树冠 —— 参考也没做相机碰撞；
  树的位置已经从 6~12m 推到 8.5~14m 减少概率。
- **主场景里的两只飞鼠**（`scripts/room_demo/flying_squirrel.gd`）仍是旧的 primitive 模型，
  它们有自己的巡游/叼道具/避火行为与回归测试。要换成这套动态模型，需要一个
  「行为驱动 creature」的适配层（把 `global_position`/朝向喂给 `pos`/`ang`，再按 0.34m 缩放），
  属于下一步，不在本次改动里。
