# 主场景 Demo：控制室 + 两个观察房间

`scenes/main.tscn` 现在是新的 **3D 控制室 demo**；旧的 3 轮可玩 demo 仍在
`scenes/game_root.tscn`，原场景没有改动。本文只记录新 demo 的玩法和 Scope 缩小决定。

## 1. 一句话玩法

玩家被关在控制室里，面对墙上的监控大屏和滚动屏；坐进椅子后**仍然保持第一人称视角**，
只是键鼠可以操作墙面屏幕。用 4 路摄像头观察两个房间里的两个 NPC，用激光/截图引导他们
找线索。NPC 找到线索会自动拍照；玩家可以把任意张照片拖到滚动屏，点击“发送”后统一判定，
组合出门禁码 `A-317`、水+被子提示或截图目标；门解锁后回到门口按 `E` 离开。

> 监控台仍是墙上的 3D 物理屏幕；当前的滚动屏是 HUD 右上角面板，支持拖放照片和发送。
> 坐下后鼠标点击通过射线换算成屏幕纹理坐标后转发进监控 SubViewport。

## 2. 操作

| 输入 | 作用 |
|---|---|
| `WASD` | 第一人称移动（有起步加速/松键减速，走路时轻微头部起伏） |
| 鼠标 | 看（非坐下时捕获鼠标） |
| 靠近椅子 `F` | 坐下 / 站起；坐下后仍是第一人称看墙上的屏幕 |
| 坐下后点墙上画面 | 放大该摄像头（鼠标射线转发到屏幕 SubViewport） |
| 放大画面右键 | 朝画面里的位置发一束激光，引导 NPC |
| `S`（坐下、放大画面时） | 截图当前画面，照片进底部仓库 |
| 把底部照片拖到滚动屏 | 可放任意张；点击“发送”统一组合/引导 NPC |
| `E`（靠近水桶/被子） | 打湿自己（5 秒）或披上湿被子（30 秒） |
| `E`（靠近门） | 门解锁后离开；未解锁只提示 |
| `R`（完成界面） | 重开 |

## 3. 内容与数值（Scope 缩小版）

- **房间**：1 个 16×12m、净高 3.4m 的控制室 + 原型地图上的舞台/后台/侧门观察区。
  舞台约 18×17m、净高 6.4m；后台从 10×8m 扩到 **15×12m**，中间是 1.5m 宽的连接通道；
  后台前墙经短通道连接 **无面人房间**（原侧门小房间）。玩家控制室的后墙旧检修隧道已封死，
  玩家房不再直通舞台；无面人房间前门经短走廊接到玩家房后墙。
  拿到两个线索后，两名 NPC 会从舞台/后台 → 后台侧门 → 无面人房间 → 玩家房汇合，
  汇合后解锁玩家房前门，玩家带 NPC 从前门离开触发 **GOOD END**。
  无面人起点在无面人房间，玩家坐下时它仍会继续巡逻。
  观察区有舞台地台/幕布/大熊、后台道具堆盲区、地毯、沙发、书架、柜子、花箱和墙板。
  控制室（玩家所在房间）不在这张原型图上，位置保持独立。
- **椅子 / 屏幕**：椅子放在监控屏正前方约 1.7m，椅背朝门，坐下后正对屏幕；坐姿视高 1.36m。
  监控屏和滚动屏都是墙上的 3D 物理屏（SubViewport 贴 QuadMesh），拖放区按 3D 投影对齐。
- **镜头**：第一人称画面经过 `lens_distortion.gdshader` 轻微桶形畸变；HUD 在更高 CanvasLayer，
  不受畸变影响。放大画面有“← 返回 4 路画面”按钮，`Esc`/退格也可退出放大（站起仍用 `F`）。
  玩家自己的 avatar 放在 layer 2，第一人称相机剔除该层，避免看到模型内壁。
- **烧毁画面**：机位过载后画面切换成动态雪花噪声，不保留最后一帧。
- **摄像头**：按地图放 C1 舞台全景、C2 舞台/后台门口、C3 后台主视角、C4 侧门；
  机位贴墙装在接近天花板的位置，俯视房间，画面带广角桶形/鱼眼畸变，
  并叠加老电视的扫描暗纹、颗粒和边缘压暗。
- **停留/过载**：每台停留 **45 秒**（原设定“几分钟”缩成 demo 秒数），超时过载烧毁；
  切走后 **8 秒**冷却。烧毁是本次运行内永久，重开 `R` 才恢复。
- **NPC**：`reckless`（莽撞）跑得比谨慎快、视锥较窄，收到激光会冲过去，找不到线索就跑开；
  连续跑空 3 次后会暂时忽略信号。`cautious`（谨慎）走得慢、视锥较宽，会顺着激光过去
  并仔细翻找，不会因为跑空而忽略信号。两人都会在无指令时自己巡逻/四处张望。
  移动速度已下调（莽撞约 1.65m/s、谨慎约 0.6m/s、玩家约 2.2m/s）；NPC 改用
  `CharacterBody3D + move_and_collide`（显式 delta），会被墙体和家具挡住，不再穿墙。
  每个 NPC 只在自己的房间安全内圈巡逻（离墙至少 1.2m），原地不动超过 5 秒会强制换目标；
  火焰进入 4.2m 警戒圈时切换到避火逃跑，不再长时间面壁。
  无面人进入 3.8m 威胁圈时，两人会用 **网格 A\*** 寻路到最近的家具背面盲区
  （舞台侧 CrateA/柜子后、后台道具堆后 2.4m 的空地），一旦出发就跑到盲区再停下，
  不会跑出 3.8m 就半路放弃；无面人走开 8 秒后恢复巡逻。
  无面人本身用 `move_and_collide` + 同一张网格走位，搜索圈缩小到
  内 0.8m / 中 1.7m / 外 3.0m，冲刺速度 2.1m/s，不再穿箱子直线滑行。
  **开场 50 秒后**才出现；火焰则在 **20 秒后**才出现，出现前不 tick、不伤人。
  无面人会在**玩家和 NPC** 里选最近且视线可见的目标；NPC 躲到箱子后面时射线被挡，
  就不会被选中。抓到 NPC 会触发 `npc_caught`，NPC 原地僵直 3 秒。
  NPC 的视锥 Spotlight 排除了自身 avatar 层（第 3 层），场景灯/监控画面仍正常照亮。
  Soyo 通过通用 MMD→humanoid 映射播放 Mixamo idle/walk（详见 `docs/HUMANOID_RETARGET.md`）；
  头部/双手在重定向后补了 90° 骨骼 roll 修正。鸡哥无骨骼，保留整体 bob。
  NPC 被火焰吞没或被无面人抓住会**直接死亡**（不再只是僵直）；两名 NPC 都死亡时
  画面切到 **BAD END** 覆盖层，按 `R` 重开。
- **线索**：2 个，放在房间角落/家具后面；NPC 只有走到很近且看得到时才会顺手捡，
  大多数情况需要玩家用激光或截图把他们引过去。
- **飞鼠**：舞台/后台各有 1 只（共 2 只），尺寸与钥匙/线索 primitive 的 0.34m 一致。
  会在地面巡游、展开翼膜滑翔、贴墙攀爬；碰到线索会叼起（叼取半径 0.9m），
  飞 3–6 秒后在房间内换位置放下。
  火焰敏感点覆盖 active + 烧过的红色格点；恐慌时选房间内离所有火点最远的角落，
  不再按“最近火点反方向”乱跑。
- **火焰**：主场景运行时不跑实时 GPU 求解器。视觉换成**离线烘焙的 flipbook**：
  64 帧 2048² 图集 + 每帧 8 个提取火光，运行时按 2D 火线的红色格点铺最多 32 张
  小火片（`state=1` 高火片、`state=2` 矮余烬火片），所以火焰 footprint 会跟着红线长。
  2D 火线、灼烧判定、20 秒机位烧毁、焦痕、禁区、余烬粒子和音频仍由
  `fire_system.gd` 的玩法层负责。起火点在**舞台左后角** `(-17, 0.18, -26.5)`；
  2D 火线的点燃率和模拟步长都调慢（12 秒只烧开一小片，约旧版 60% 速度），
  最大半径 20m 仍可在后期威胁 C1/C2 机位。
  火焰靠近时，两个 NPC 和无面人都会用网格 A* 穿过舞台右侧门洞撤到后台安全点
  `(10, 0, -23.5)`；NPC 的撤离会忽略本房间巡逻边界，确保能跨房间。
  NPC 一旦开始撤离会承诺到安全点，不会因为跑出 6m 警戒圈就恢复巡逻、被舞台边界
  夹回火里（火焰感知/路径来回弹的修复）。
  NPC 会记住走过的水桶/被子；玩家提示“水+被子”后学会组合。需要冲火时会先去水桶
  打湿（5 秒），学会组合则先去水桶再去被子（30 秒），再穿过火区；水桶不再给玩家打湿。
  实时 GPU 参考版本仍保留在 `scenes/demo_fire_reference.tscn`（需要较强 GPU），
  轻量对照版本在 `scenes/demo_fire.tscn`。
- **防火**：控制室和后台各有水桶，后台道具堆旁有湿被子。靠近按 `E`：水桶给 5 秒防护，
  被子给 30 秒防护；没有防护进入火场会被推回安全区。
- **拍照**：NPC 捡到线索自动拍照；靠近水桶/被子也会拍照，可用激光把 NPC 引过去。
  照片带拍摄时间、机位和缩略图（headless 下用占位纹理）。
- **滚动屏发送**：不再限制照片间隔，也不自动组合；玩家可把任意张照片拖进滚动屏，
  点击“发送”后统一判定：门禁码两半 → `A-317`；水 + 被子 → 湿被子提示；
  截图 → 让 NPC 去截图中心查看。发送后滚动屏短暂冷却并自动清屏。
- **截图**：`S` 截当前放大画面，发送后会让 NPC 去截图中心位置查看（谨慎慢走、莽撞冲过去）。
- **结束**：门禁码组合成功后门解锁；走回门口按 `E` 出现完成界面。

## 4. 文件

| 用途 | 文件 |
|---|---|
| 主场景 | `scenes/main.tscn` |
| 装配/流程 | `scripts/room_demo/room_demo.gd` |
| 第一人称玩家 | `scripts/room_demo/room_player.gd` |
| NPC 行为/视锥 | `scripts/room_demo/npc_actor.gd` |
| Avatar 运行时加载 / 归一化 / toon 材质 | `scripts/room_demo/avatar_loader.gd` |
| MMD/Bip001 → Godot humanoid 映射 | `scripts/room_demo/humanoid_bone_map.gd` |
| Mixamo → MMD 实时重定向 | `scripts/room_demo/humanoid_rig.gd` |
| 抽取纯骨架/动作源 | `tools/extract_humanoid_source.gd` |
| 二次元 toon / 描边 shader | `shaders/anime_toon.gdshader`、`shaders/anime_outline.gdshader` |
| 监控画面鱼眼 + 老电视扫描线 shader | `shaders/fisheye_feed.gdshader` |
| Blender → GLB 导出脚本 | `tools/blender/export_character.py` |
| 照片仓库/组合 | `scripts/room_demo/photo_store.gd` |
| HUD / 照片仓库 / 拖放区 | `scripts/room_demo/room_ui.gd` |
| 3D 监控屏内容 | `scripts/room_demo/monitor_ui.gd` |
| 3D 滚动屏内容 | `scripts/room_demo/scroll_screen_ui.gd` |
| 飞鼠 | `scripts/room_demo/flying_squirrel.gd` |
| 火焰玩法层（2D 火线/烧毁/禁区） | `scripts/room_demo/fire_system.gd` |
| 观察区网格寻路 / 盲区躲藏 | `scripts/room_demo/nav_grid.gd` |
| 主场景火焰视觉（flipbook 火片） | `scripts/room_demo/fire_baked_system.gd` + `shaders/fire_flipbook.gdshader` |
| 离线火焰烘焙 | `tools/bake_fire_flipbook.gd` |
| Avatar 贴图降采样 | `tools/optimize_avatar_glb.py` |
| 测试 | `tests/test_room_demo.gd` |

Avatar 资产说明见 [docs/AVATARS.md](AVATARS.md)。当前：鸡哥 = 莽撞 NPC，
Soyo = 谨慎 NPC，Tactical Lumine = 玩家。枫丹 zip 只有材质预设、没有 mesh，暂不参与 demo。

旧 demo 的回归仍走 `scenes/game_root.tscn`；`tests/test_game_root_*.gd` 已改成直接加载
`game_root.tscn`，不再假设 `main.tscn` 是旧入口。

## 5. 验证

```sh
# 独立对照 demo（F6 / --scene 运行）
godot --path . --scene scenes/demo_squirrel.tscn
godot --path . --scene scenes/demo_fire.tscn

godot --headless --path . --script tests/test_room_demo.gd    # 134 checks
godot --headless --path . --script tests/test_room_hide_nav.gd # 39 checks
godot --headless --path . --script tests/test_mmd_humanoid_map.gd # 30 checks
godot --headless --path . --script tests/test_room_spawn_delay.gd # 7 checks
godot --headless --path . --script tests/test_room_meet.gd # 7 checks
godot --headless --path . --script tests/test_room_water_learning.gd # 6 checks
godot --headless --path . --script tests/run_all.gd           # 40 suites
```

交互自检：

1. 开局走到椅子旁按 `F`，确认 4 路画面出现；
2. 点 C1 放大，右键画面一点，观察 NPC 是否转向/跑去目标；
3. 等 NPC 捡到线索，底部出现照片；按 `S` 再截一张；
4. 把两张门禁码照片拖到滚动屏，确认出现 `A-317` 且门变绿；
5. 站起走回门按 `E`，确认完成界面。

## 6. 已知简化

- 鸡哥（莽撞）、Soyo（谨慎）、Tactical Lumine（玩家）已换成模型；枫丹 zip 只有材质
  预设、没有 mesh，暂不参与 demo（见 `docs/AVATARS.md`）；
- 模型没有可用的跑步动画：Soyo/Lumine 只做了上臂放下的 A-pose，鸡哥是无骨骼静态模型；
- NPC 的普通游走仍是 waypoint 直线；只有躲无面人/无面人巡逻走网格 A*，
  没有动态避让（NPC 之间不会互相绕行）；
- 照片缩略图在 headless 下是占位色块；真实运行会截 SubViewport 画面；
- 主场景火焰是离线烘焙的 flipbook 回放，不跑实时求解器；重新烘焙用
  `godot --path . --script tools/bake_fire_flipbook.gd`，产物落在
  `external-assets/generated/`（不入库；缺失时自动回退旧火焰视觉）。
  参考 GPU 版本仍在 `demo_fire_reference`，在这台 AMD 机器上实时只有约 4 FPS；
- 没有动画/音效/字幕；数值为 demo 尺度，不是最终设计；
- 摄像头过载只做光效 + 机位烧毁，没有做物理爆炸伤害。
