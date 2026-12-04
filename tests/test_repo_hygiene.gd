extends SceneTree
## 仓库卫生守卫：`scripts/`、`tests/` 下的 `.gd` 与 `shaders/` 下的 `.gdshader`
## 都必须有同名 `.uid`。
##
## Godot 4.4+ 用 `.uid` 稳定资源引用；漏提交会在下次编辑器导入时随机生成，
## 造成 diff 噪音与引用漂移（见 MEMORY.md §2.10）。本测试把它变成可回归的约束。

var _checks := 0
var _failed := 0


func _initialize() -> void:
	_walk("res://scripts", ".gd")
	_walk("res://tests", ".gd")
	_walk("res://shaders", ".gdshader")
	print("----")
	if _failed == 0:
		print("REPO_HYGIENE_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("REPO_HYGIENE_TEST_FAIL (%d/%d failed)" % [_failed, _checks])
		quit(1)


func _walk(path: String, extension: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		_check("目录可打开: %s" % path, false)
		return
	for file_name in dir.get_files():
		if file_name.ends_with(extension):
			var resource_path := path + "/" + file_name
			_check("%s 有同名 .uid" % resource_path, FileAccess.file_exists(resource_path + ".uid"))
	for sub_dir in dir.get_directories():
		_walk(path + "/" + sub_dir, extension)


func _check(label: String, ok: bool) -> void:
	_checks += 1
	if ok:
		print("PASS  ", label)
	else:
		_failed += 1
		printerr("FAIL  ", label)
