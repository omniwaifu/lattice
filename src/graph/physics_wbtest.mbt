///|
fn physics_fixture() -> String {
  "{\"nodes\":[{\"slug\":\"a/index\",\"url\":\"/a/index/\",\"title\":\"A\"},{\"slug\":\"b/index\",\"url\":\"/b/index/\",\"title\":\"B\"},{\"slug\":\"isolated\",\"url\":\"/isolated/\",\"title\":\"I\"}],\"edges\":[{\"source\":\"a/index\",\"target\":\"b/index\"},{\"source\":\"b/index\",\"target\":\"a/index\"},{\"source\":\"a/index\",\"target\":\"a/index\"}]}"
}

///|
test "map preserves every identity and isolated note, deduplicates springs, and is deterministic" {
  let a = prepare_map(physics_fixture()).unwrap()
  let b = prepare_map(physics_fixture()).unwrap()
  assert_eq(a.nodes.length(), 3)
  assert_eq(a.links.length(), 1)
  for i = 0; i < 40; i = i + 1 {
    a.step(8)
    b.step(8)
  }
  assert_eq(a.snapshot(), b.snapshot())
  assert_true(!a.active())
  assert_true(a.xs.iter().all(x => x.is_finite()))
  let settled = a.snapshot()
  a.step(8)
  assert_eq(a.snapshot(), settled)
}

///|
test "drag pins a node, moves its neighbors, and release restarts a cooled simulation" {
  let simulation = prepare_map(physics_fixture()).unwrap()
  for i = 0; i < 40; i = i + 1 {
    simulation.step(8)
  }
  let neighbor = simulation.xs[1]
  assert_true(simulation.pin(0, 400.0, 200.0))
  assert_true(simulation.active())
  simulation.step(8)
  assert_eq(simulation.xs[0], 400.0)
  assert_eq(simulation.ys[0], 200.0)
  assert_true((simulation.xs[1] - neighbor).abs() > 1.0)
  assert_true(simulation.release(0))
  simulation.step(8)
  assert_true(simulation.xs[0] != 400.0)
  assert_true(!simulation.pin(-1, 0.0, 0.0))
  assert_true(!simulation.pin(3, 0.0, 0.0))
  assert_true(!simulation.pin(0, 100001.0, 0.0))
  assert_true(!simulation.pin(0, 0.0 / 0.0, 0.0))
  assert_true(!simulation.release(3))
}

///|
test "map rejects broken topology instead of silently omitting records" {
  for
    source in [
      "broken", "{}", "{\"nodes\":[{}],\"edges\":[]}", "{\"nodes\":[],\"edges\":[{\"source\":\"a\",\"target\":\"b\"}]}",
    ] {
    assert_true(prepare_map(source) is Err(_))
  }
  let empty = prepare_map("{\"nodes\":[],\"edges\":[]}").unwrap()
  empty.step(8)
  empty.reheat()
  assert_true(!empty.active())
  assert_true(!empty.pin(0, 0.0, 0.0))
}

///|
test "coincident pins and large tick requests stay bounded" {
  let map = prepare_map(physics_fixture()).unwrap()
  assert_true(map.pin(0, 0.0, 0.0))
  assert_true(map.pin(1, 0.0, 0.0))
  assert_true(map.release(0))
  assert_true(map.release(1))
  map.step(1000000)
  assert_eq(map.ticks, 8)
  assert_true(map.xs.iter().all(x => x.is_finite()))
  assert_true(map.xs[0] != map.xs[1])
}
