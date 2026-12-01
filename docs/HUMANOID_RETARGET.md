# MMD → Godot humanoid 动画重定向

room demo 的谨慎 NPC 使用 **Soyo（MMD 骨骼）**，但动作来自 Mixamo/Lumine 的
**Bip001** 骨架。两者骨骼名、rest pose、骨骼朝向都不同，不能直接共享 Animation 轨道。

这里用一套通用的 **MMD → Godot humanoid** 映射，把两边骨架归一到
`SkeletonProfileHumanoid` 的槽位，再用与 Godot `RetargetModifier3D` 相同的
rest 修正公式做运行时重定向。

## 1. 文件

| 文件 | 作用 |
| --- | --- |
| `scripts/room_demo/humanoid_bone_map.gd` | 通用映射表：MMD / Bip001 → humanoid 槽位 |
| `scripts/room_demo/humanoid_rig.gd` | 隐藏源骨架 + 播放动作 + 实时重定向到目标骨架 |
| `tools/extract_humanoid_source.gd` | 把完整 Mixamo GLB 剥成只含骨架/3 个动作的 `.res` |
| `external-assets/generated/lumine_humanoid_source.res` | 抽取结果（本地生成，gitignore，不提交） |

## 2. 标准槽位

以 Godot 的 `SkeletonProfileHumanoid` 为准，核心映射：

| humanoid 槽位 | MMD（Soyo） | Bip001（Lumine/Mixamo） |
| --- | --- | --- |
| Hips | `腰` | `Bip001 Pelvis` |
| Spine | `上半身` | `Bip001 Spine` |
| Chest | `上半身2` | `Bip001 Spine1` |
| UpperChest | `上半身3` | `Bip001 Spine2` |
| Neck | `首` | `Bip001 Neck` |
| Head | `頭` | `Bip001 Head` |
| LeftShoulder | `肩.L` | `Bip001 L Clavicle` |
| LeftUpperArm | `腕.L` | `Bip001 L UpperArm` |
| LeftLowerArm | `ひじ.L` | `Bip001 L Forearm` |
| LeftHand | `手首.L` | `Bip001 L Hand` |
| LeftUpperLeg | `足.L` | `Bip001 L Thigh` |
| LeftLowerLeg | `ひざ.L` | `Bip001 L Calf` |
| LeftFoot | `足首.L` | `Bip001 L Foot` |
| LeftToes | `足先EX.L` | `Bip001 L Toe0` |

右侧同理；`MMD_TO_HUMANOID` 里还带了 `_L`、`腕左`、`肘.L`、`つま先.L` 等常见别名。
每个槽位取第一个命中的骨骼，不会重复驱动同一根骨头。

当前核心覆盖 **21 个槽位**（Hips/脊柱/颈头/肩臂手/腿脚趾）。手指、眼球、Jaw 尚未映射：
Soyo 的 MMD 身体骨架没有对应的标准手指骨，Mixamo 源也没有必要为 NPC 走路驱动它们；
如果以后换带手指的 MMD 模型，在表里继续加 `LeftIndexProximal` 等槽位即可。

## 3. 重定向公式

`humanoid_rig.gd` 使用 `RetargetModifier3D` 的非 global 模式公式：

```text
tgt_pose.basis = tgt_parent_rest^-1 * src_parent_rest
                 * src_pose.basis * src_rest^-1
                 * src_parent_rest^-1 * tgt_parent_rest * tgt_rest
```

- 每个映射骨骼只重定向 **rotation**；
- **position 不参与**：Mixamo 的 `walk_forward` 在 Hips 上带根位移（1.5s 前移约
  0.62m），NPC 的世界位置由 `CharacterBody3D`/AI 控制，套根位移会让模型相对身体
  滑动；保持目标骨架的 rest position，只动关节；
- scale 不重定向；
- 关节按 rest 修正，所以 MMD 的 A/T-pose 与 Bip001 的 rest 差异不会把腿/手拧反；
- Soyo 的 `Spine` / `Head` / `LeftHand` / `RightHand` 骨骼 roll 与 Bip001 差 90°，
  `HUMANOID_ROTATION_FIX_DEG` 会在重定向后的局部旋转上补一个绕 Y 轴的 -90° 修正。

## 4. 源资产为什么要抽取

完整 `lumine_mixamo_animations.glb` 含 Lumine 网格和贴图，运行时用
`GLTFDocument` 同步加载约 **28s**（headless 也慢），不可接受。

`tools/extract_humanoid_source.gd` 离线执行一次：

```bash
godot --headless --path . --script tools/extract_humanoid_source.gd
```

它会：

1. 加载 Mixamo GLB；
2. 删掉全部 MeshInstance3D（不打包贴图/材质）；
3. 只保留 `idle_standing` / `walk_forward` / `run_forward`；
4. 保存成约 **362KB** 的 `lumine_humanoid_source.res`。

运行时加载这个 `.res` 约几秒内完成（headless 总启动 ~4s），然后仍然走通用
MMD→humanoid 重定向。资产缺失时 `humanoid_rig.setup()` 返回 false，NPC 自动回退到
原有的程序化 idle/walk（鸡哥本来就没有骨架，只做整体 bob）。`test_mmd_humanoid_map.gd`
在 clean clone 没有 Soyo/源 `.res` 时会安全跳过，只验证映射表本身。

## 5. 新增一个 MMD 模型

1. 用 `avatar_loader.load_avatar()` 载入 GLB；
2. 找到骨骼数最多的身体 `Skeleton3D`；
3. 若骨骼名不在表里，在 `MMD_TO_HUMANOID` 对应槽位加候选名；
4. `rig.bind_target(skeleton)`，成功后 NPC 每帧 `rig.drive("idle_standing"/"walk_forward", delta)`；
5. 用 `tests/test_mmd_humanoid_map.gd` 检查至少 18 个核心槽位能命中。

## 6. 验证

```bash
godot --headless --path . --script tests/test_mmd_humanoid_map.gd   # 30 checks
godot --headless --path . --script tests/test_room_hide_nav.gd      # 39 checks
godot --headless --path . --script tests/run_all.gd                 # 40 suites
```
