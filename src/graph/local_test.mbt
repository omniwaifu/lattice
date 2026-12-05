///|
test "local graph selects incoming and outgoing neighbors and rejects missing center" {
  let source = "{\"nodes\":[{\"slug\":\"a\",\"url\":\"/a/\",\"title\":\"A\"},{\"slug\":\"b\",\"url\":\"/b/\",\"title\":\"B\"},{\"slug\":\"c\",\"url\":\"/c/\",\"title\":\"C\"}],\"edges\":[{\"source\":\"b\",\"target\":\"a\"},{\"source\":\"a\",\"target\":\"b\"}]}"
  let output = @graph.local_layout(source, "/a/")
  assert_true(output.contains("\"/a/\""))
  assert_true(output.contains("\"/b/\""))
  assert_true(!output.contains("\"/c/\""))
  assert_eq(output, @graph.local_layout(source, "/a/"))
  assert_eq(@graph.local_layout(source, "/missing/"), "{}")
  assert_eq(@graph.local_layout("broken", "/a/"), "{}")
}

///|
test "local views and layouts carry folder context for colliding titles" {
  let source = "{\"nodes\":[{\"slug\":\"a\",\"url\":\"/a/\",\"title\":\"Docker\",\"path\":\"Tools\"},{\"slug\":\"b\",\"url\":\"/b/\",\"title\":\"Docker\",\"path\":\"Cloud\"},{\"slug\":\"c\",\"url\":\"/c/\",\"title\":\"Hub\"}],\"edges\":[{\"source\":\"b\",\"target\":\"a\"},{\"source\":\"c\",\"target\":\"a\"}]}"
  let output = @graph.local_layout(source, "/a/")
  assert_true(output.contains("\"path\":\"Tools\""))
  assert_true(output.contains("\"path\":\"Cloud\""))
  // Only the colliding notes carry a path.
  assert_eq(output.split("\"path\"").count(), 3)
}
