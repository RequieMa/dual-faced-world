extends RefCounted
## 通用 humanoid 骨骼映射表。
##
## Godot 的 SkeletonProfileHumanoid 定义了 56 个标准槽位（Hips / Spine /
## LeftUpperArm / LeftUpperLeg ...）。MMD 和 Mixamo/Bip001 的骨骼名都不是这套
## 槽位名，所以这里用“槽位 → 候选骨骼名”的表把两边的骨架都归一到 humanoid。
##
## 这张表可以独立复用：任何 MMD 模型只要能命中下面的标准名/常见别名，就能和
## Bip001/Mixamo 动作共用同一套重定向；反过来也可以把 Bip001 换到别的源。
## 映射只取每个槽位第一个命中的骨骼，不会重复驱动同一根骨头。

const MMD_TO_HUMANOID := {
	"Hips": ["腰", "センター", "下半身"],
	"Spine": ["上半身"],
	"Chest": ["上半身2"],
	"UpperChest": ["上半身3"],
	"Neck": ["首"],
	"Head": ["頭"],
	"LeftEye": ["目_L", "目.L"],
	"RightEye": ["目_R", "目.R"],
	"LeftShoulder": ["肩.L", "肩_L", "肩左"],
	"LeftUpperArm": ["腕.L", "腕_L", "腕左"],
	"LeftLowerArm": ["ひじ.L", "ひじ_L", "肘.L", "肘_L"],
	"LeftHand": ["手首.L", "手首_L", "手首左"],
	"RightShoulder": ["肩.R", "肩_R", "肩右"],
	"RightUpperArm": ["腕.R", "腕_R", "腕右"],
	"RightLowerArm": ["ひじ.R", "ひじ_R", "肘.R", "肘_R"],
	"RightHand": ["手首.R", "手首_R", "手首右"],
	"LeftUpperLeg": ["足.L", "足_L", "脚.L", "脚_L"],
	"LeftLowerLeg": ["ひざ.L", "ひざ_L", "膝.L", "膝_L"],
	"LeftFoot": ["足首.L", "足首_L", "足首左"],
	"LeftToes": ["足先EX.L", "足首先.L", "つま先.L", "足先.L"],
	"RightUpperLeg": ["足.R", "足_R", "脚.R", "脚_R"],
	"RightLowerLeg": ["ひざ.R", "ひざ_R", "膝.R", "膝_R"],
	"RightFoot": ["足首.R", "足首_R", "足首右"],
	"RightToes": ["足先EX.R", "足首先.R", "つま先.R", "足先.R"],
}

## 个别 MMD 骨骼的 roll 与 Bip001 差 90°；在重定向后的局部旋转上补一个
## 绕骨骼 Y 轴的修正。当前 Soyo 的头和双手需要这两条。
const HUMANOID_ROTATION_FIX_DEG := {
	"Spine": -90.0,
	"Head": -90.0,
	"LeftHand": -90.0,
	"RightHand": -90.0,
}

const BIP001_TO_HUMANOID := {
	"Hips": ["Bip001 Pelvis"],
	"Spine": ["Bip001 Spine"],
	"Chest": ["Bip001 Spine1"],
	"UpperChest": ["Bip001 Spine2"],
	"Neck": ["Bip001 Neck"],
	"Head": ["Bip001 Head"],
	"LeftShoulder": ["Bip001 L Clavicle"],
	"LeftUpperArm": ["Bip001 L UpperArm"],
	"LeftLowerArm": ["Bip001 L Forearm"],
	"LeftHand": ["Bip001 L Hand"],
	"RightShoulder": ["Bip001 R Clavicle"],
	"RightUpperArm": ["Bip001 R UpperArm"],
	"RightLowerArm": ["Bip001 R Forearm"],
	"RightHand": ["Bip001 R Hand"],
	"LeftUpperLeg": ["Bip001 L Thigh"],
	"LeftLowerLeg": ["Bip001 L Calf"],
	"LeftFoot": ["Bip001 L Foot"],
	"LeftToes": ["Bip001 L Toe0"],
	"RightUpperLeg": ["Bip001 R Thigh"],
	"RightLowerLeg": ["Bip001 R Calf"],
	"RightFoot": ["Bip001 R Foot"],
	"RightToes": ["Bip001 R Toe0"],
}


## 把一根骨架映射成 { humanoid_slot: bone_index }。
static func map_skeleton(skeleton: Skeleton3D, mapping: Dictionary) -> Dictionary:
	var result := {}
	if skeleton == null:
		return result
	for slot in mapping:
		for candidate in mapping[slot]:
			var index := skeleton.find_bone(String(candidate))
			if index >= 0:
				result[String(slot)] = index
				break
	return result


## SkeletonProfileHumanoid 的槽位顺序，root→肢体，方便按父级优先应用。
static func humanoid_slots() -> Array[String]:
	var result: Array[String] = []
	var profile := SkeletonProfileHumanoid.new()
	for index in profile.get_bone_size():
		result.append(String(profile.get_bone_name(index)))
	return result
