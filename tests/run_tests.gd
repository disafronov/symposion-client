extends SceneTree

## Dependency-free test runner executed with:
##   godot --headless --path . --script res://tests/run_tests.gd

const TEST_SCRIPTS: Array[String] = [
	"res://tests/test_protocol.gd",
	"res://tests/test_router_session.gd",
	"res://tests/test_contract.gd",
	"res://tests/test_telegram.gd",
	"res://tests/test_app.gd",
	"res://tests/test_ui.gd",
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var total := 0
	var failed := 0
	for path: String in TEST_SCRIPTS:
		var script: GDScript = load(path)
		if script == null or not script.can_instantiate():
			print("FAIL load %s" % path)
			failed += 1
			continue
		var probe: RefCounted = script.new()
		var method_names: Array[String] = []
		for method_info: Dictionary in probe.get_method_list():
			var method_name := str(method_info.name)
			if method_name.begins_with("test_"):
				method_names.append(method_name)
		for method_name: String in method_names:
			total += 1
			var suite: RefCounted = script.new()
			suite.begin_test(method_name, self)
			await suite.call(method_name)
			if suite.has_method("cleanup"):
				suite.cleanup()
			if suite.failures.is_empty():
				print("PASS %s::%s" % [path.get_file(), method_name])
			else:
				failed += 1
				for item: String in suite.failures:
					print("FAIL %s::%s" % [path.get_file(), item])
	print("%d tests, %d failed" % [total, failed])
	quit(1 if failed > 0 else 0)
