# 场景尺度设计

参考真实空间和人体比例后，舞台从 13×14m / 4.6m 净高扩大到：

| 区域 | 尺寸 | 说明 |
| --- | --- | --- |
| 舞台 | 18m × 17m，净高 6.4m | 接近真实剧院台口/舞台包络；台口参考约 15.8m × 7.65m |
| 舞台地台 | 14m × 10m | 给营火、道具、NPC 和玩家留出活动区 |
| 控制室 | 16m × 12m，净高 3.4m | 保持原控制室尺度 |
| 后台 | 10m × 8m，净高 3.06m | 保持原后台尺度 |
| 玩家 | 1.6m capsule / 1.66m 相机 | 门洞 2.4m，形成明确人体比例 |
| 检修通道 | 1.5m 宽 | 单人通过，接近真实后台通道 |

参考：

- [O'Shaughnessy Theater technical specifications](https://oshag.stkate.edu/wp-content/uploads/2019/05/OShaughnessy-Technical-Specifications-2018-2019.pdf)（台口约 15.82m 宽 × 7.65m 高）
- [Human Scale (Architecture)](https://www.mfm.sk/en/glossary/human-scale)

## 设计结果

- 舞台比旧版宽约 38%、深约 21%，净高从 4.6m 提升到 6.4m；
- 台口/灯具/侧幕纳入舞台比例；
- 火场和安全区、C1/C2 机位重新按新舞台布局；
- 通关道具随机点限制在舞台/后台安全锚点；
- 无面人搜索圈和巡逻路径同步扩大到新空间。

`tests/test_room_scale.gd` 负责检查舞台地面、净高、地台、门高和机位高度。
