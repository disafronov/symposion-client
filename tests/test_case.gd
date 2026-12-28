extends RefCounted

## Minimal assertion helper for the dependency-free GDScript test runner.

var tree: SceneTree
var current_test := ""
var failures: Array[String] = []


func begin_test(test_name: String, p_tree: SceneTree) -> void:
	current_test = test_name
	tree = p_tree
	failures = []


func fail(message: String) -> void:
	failures.append("%s: %s" % [current_test, message])


func assert_true(value: bool, message: String = "") -> void:
	if not value:
		fail(message if message != "" else "expected true")


func assert_false(value: bool, message: String = "") -> void:
	if value:
		fail(message if message != "" else "expected false")


func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if actual != expected:
		fail(
			(
				"%s (expected %s, got %s)"
				% [message if message != "" else "values differ", str(expected), str(actual)]
			)
		)


func assert_ne(actual: Variant, unexpected: Variant, message: String = "") -> void:
	if actual == unexpected:
		fail(message if message != "" else "value unexpectedly equals %s" % str(unexpected))


func assert_null(value: Variant, message: String = "") -> void:
	if value != null:
		fail(message if message != "" else "expected null, got %s" % str(value))


func assert_not_null(value: Variant, message: String = "") -> void:
	if value == null:
		fail(message if message != "" else "expected non-null value")


func assert_contains(text: String, fragment: String, message: String = "") -> void:
	if not text.contains(fragment):
		fail(
			(
				"%s (expected %s to contain %s)"
				% [message if message != "" else "text mismatch", text, fragment]
			)
		)


func assert_not_contains(text: String, fragment: String, message: String = "") -> void:
	if text.contains(fragment):
		fail(
			(
				"%s (expected %s not to contain %s)"
				% [message if message != "" else "text mismatch", text, fragment]
			)
		)


func wait_for(predicate: Callable, description: String = "condition", max_frames: int = 60) -> void:
	for _frame in max_frames:
		if bool(predicate.call()):
			return
		await tree.process_frame
	fail("timed out waiting for %s" % description)
