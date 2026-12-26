///|
test "builder inline layout retains recursive discovery" {
  let config = public_projection_test_config()
  let site = @config.parse(
    "title = Recursive\nbase_url = https://example.test\n" +
    "[[collections]]\nname = notes\ndir = content\n" +
    "schema = title:String\nrecursive = true\n",
  ).unwrap()
  let layout = load_project_layout({ ..config, site, collections_path: None, }).unwrap()
  assert_true(layout.collections[0].recursive)
}
