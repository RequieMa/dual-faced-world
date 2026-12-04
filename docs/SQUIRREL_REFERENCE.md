# 蜜袋鼯（参考 3d(1).html 的程序化复刻）

参考文件：

`E:\Users\86139\xwechat_files\wxid_sclfrdlrth3l11_a7be\msg\file\2026-11\3d(1).html`

**逐条对照参考重写**：身体、尾巴、四肢、翼膜、耳朵全部每帧按骨架重新生成，没有任何导入模型/贴图/动画。
早期那版静态摆件（一次性生成、球体拼装、unshaded、没有骨架）已经删除。

这套代码现在有两个去处：

- **本仓库**：`scripts/room_demo/flying_squirrel.gd` 用的就是它 —— 场景里两只飞鼠的视觉模型；
- **独立 showcase 工程**：`../procedural-glider`（小树林场景、轨道相机、鼠标交互、HUD 全套，
  以及包含相机/输入断言的 55 条测试）。截图、操作说明、完整体验都在那边。

## 文件（本仓库保留的部分）

| 文件 | 作用 |
| --- | --- |
| `scripts/creature/glider_genome.gd` | 参考的 genome：6 套配色 + 身体/头/尾巴/腿/翼膜参数；seed 1 是手调的「奶茶」个体 |
| `scripts/creature/dyn_tube.gd` | 动态管道网格（参考的 `DynTube`）：每帧重扫椭圆截面环，顶点色只烘焙一次 |
| `scripts/creature/glider_creature.gd` | 骨架推进 + 网格重建（参考的 `Glider3`） |
| `scripts/room_demo/flying_squirrel.gd` | 游戏内行为（巡游/滑翔/爬墙/叼道具/避火）+ 视觉适配（见下） |
| `shaders/creature_toon.gdshader` | 顶点色三阶卡通；描边复用 `shaders/anime_outline.gdshader` 作 next_pass |
| `tests/test_glider_creature.gd` | 42 条 headless 断言（genome 复现、骨架→网格绑定、步态、滑翔、IK、翼膜咬合） |
| `tests/test_room_squirrel.gd` | 21 条：行为回归 + 模型挂载/缩放/跟随/恐慌展翼 |

场景、相机、输入、地面网格贴花（`squirrel_demo.gd` / `demo_squirrel.tscn` /
`creature_grove_grid.gdshader`）已经随 showcase 移出本仓库。

## 游戏内怎么用

`flying_squirrel.gd` 自己保留行为，把 cinematic 状态喂给模型：

```gdscript
_creature.tick_driven(delta, local_position, _heading, FLOOR_Y,
    height_above_floor / scale + WALK_Y, glide_blend, speed / scale)
```

- `tick_driven()`：外部驱动模式，模型不做自己的转向/前进，只推进骨架和网格；
- `base_height`：节点所在地面高度（房间 `FLOOR_Y`），geometry 的 `y=0` 对应它；
- `foot_y`：贴地时踩地面，飞起来/爬墙时脚跟着身体，不会拉长去够地面；
- 缩放按**可叼线索 primitive 的实际尺寸**推导（`SIZE / NATURAL_LENGTH`），道具改比例也不会脱节；
- 描边宽度按 `1/scale` 补偿，缩到 0.34m 后仍有约 2.5mm 世界尺寸；
- 观察室是深色 + glow 场景，只从暖色系（奶茶/肉桂/焦糖）挑个体，避免白化配色糊成光晕。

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
7. **配色、几何、姿态参数**取自参考的数值（除「已知差异」列出的几处偏差）。

另外两处是为了观感做的偏离参考的修正：

- **后腿弯折平面**：参考用 `B*0.7 + N*0.3`，会把膝盖顶到髋部上方、大腿埋进身体；
  改成 `B*0.25 + N*side*0.7 + 前后向 0.9`，膝盖落在髋附近并伸出轮廓。
- **朝向阻尼**：`body_fwd` 对 `fwd` 做 0.35/帧阻尼、脊柱每节再对上一帧平滑 0.30/帧，
  快掉头时不再「头先甩、身体一节节追」（弯折锥仍在最后兜底，链长不变）。

## 移植时踩到的三个坑（都已在代码注释里标注）

- **绕序**：Godot 的正反面约定与右手螺旋相反（`PlaneMesh` 的三角形法线朝 −Y，而法线存 +Y）。
  所以参考里每个三角形的索引都反着写，否则网格会内外翻。
- **写进 COLOR 通道的颜色是线性空间**：genome 里的 hex 是 sRGB，直接塞进 `ARRAY_COLOR`
  / MultiMesh 实例色会整体偏白（`tint` 这种 `source_color` uniform 引擎会转，顶点色不会）。
  所有顶点色与实例色都过 `Color.srgb_to_linear()`。
- **法线用解析式**：管道的法线直接由椭圆径向 + 半径锥度给出，不每帧
  `computeVertexNormals()`；翼膜用网格中心差分。省下的时间就是每帧全网格重建的预算。

## 性能

- 每帧重建：身体 72×18、4 条肢 10×8、2 片翼膜 12×7、2 根描边管 12×5 —— 约 1.5k 顶点
  （与参考的 72/18 一致）。
- `glider_creature.gd` 的 `tick()`（骨架 + 全部网格重建）实测 **0.82 ms/帧**（RTX 3070 Ti）。
  房间里两只飞鼠合计约 1.6 ms。
- 顶点色、索引都是一次性烘焙，每帧只写 `position` / `normal`，然后
  `clear_surfaces() + add_surface_from_arrays()`。

## 测试

本仓库（游戏依赖的部分，42 条）：

```bash
godot --headless --path . --script tests/test_glider_creature.gd
```

其中与「每帧重扫」直接相关的断言（做过变异测试验证：把 `_rebuild_body()` 注释掉会红
`走两步之后身体顶点真的被重扫了 0/1298`）：

- 第 0 环中心 ≈ `head - origin`、最后一环中心 ≈ 尾巴尖；
- 走 20 帧后超过一半身体顶点位移 > 1e-3；
- 翼膜 Coons 四角分别咬在肩/胯/前后脚上（2cm 容差）；
- 顶点色里能找到 `fur.srgb_to_linear()`（防止颜色空间回退）；
- 挪到 100m 外网格仍然写在局部空间；
- 两骨 IK 骨长守恒、尾巴链长、全网格无 NaN。

相机/输入/HUD 那部分断言随 showcase 走（`../procedural-glider/tests`，55 条）。

## 已知差异

- 曲线用均匀参数 Catmull-Rom，参考是 centripetal：控制点间距够均匀，肉眼无差；
  若把 `seg_len`/`tail_seg` 拉到差异很大，中段会略微过冲。
- 参考里身体底部会切进地面（`WALK_Y 0.13` < 身体半径），复刻保留了这个行为。
- 眼球用带描边的 toon 材质，参考是 MeshPhong（有球面高光）：近景少一点湿润感。
- 快速掉头时身体会卷成 C 再展开 —— 这是参考本身的行为（已逐帧渲染对照确认）。
