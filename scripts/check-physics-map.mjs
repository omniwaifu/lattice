import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {performance} from 'node:perf_hooks';
import * as js from '../_build/js/debug/build/kurisu/lattice/examples/local_graph/local_graph.js';

const bytes = readFileSync(new URL('../_build/wasm-gc/debug/build/kurisu/lattice/examples/local_graph/local_graph.wasm', import.meta.url));
const module = await WebAssembly.compile(bytes, {builtins: ['js-string'], importedStringConstants: '_'});
const wasm = (await WebAssembly.instantiate(module, {})).exports;
const graph = n => ({
  nodes: Array.from({length: n}, (_, i) => ({slug: `folder-${i % 17}/note-${i}`, title: `Note ${i}`, url: `/notes/folder-${i % 17}/note-${i}/`})),
  edges: Array.from({length: n - 1}, (_, i) => ({source: `folder-${i % 17}/note-${i}`, target: `folder-${(i + 1) % 17}/note-${i + 1}`})),
});
for (const n of [110, 1000, 5000, 10000]) {
  const input = JSON.stringify(graph(n)), timings = {};
  let expected;
  for (const [name, api] of [['js', js], ['wasm-gc', wasm]]) {
    const start = performance.now(), metadata = JSON.parse(api.map_load(input));
    assert.equal(metadata.nodes.length, n); assert.equal(metadata.edges.length, n - 1);
    const loadMs = performance.now() - start, steps = [];
    let frame;
    for (let batch = 0; batch < (n <= 1000 ? 130 : 16); batch++) {
      const before = performance.now(); frame = JSON.parse(api.map_tick(2)); steps.push(performance.now() - before);
      assert.equal(frame.positions.length, n * 2); assert.ok(frame.positions.every(Number.isFinite));
      if (!frame.active) break;
    }
    if (n <= 1000) assert.equal(frame.active, false);
    // Floating-point engines can round approximated forces differently; compare
    // numerically, not by JSON serialization or bit-exact transcendental output.
    if (expected) frame.positions.forEach((value, i) => assert.ok(Math.abs(value - expected.positions[i]) < 1e-7, `${n}: position ${i}`));
    expected = frame;
    timings[name] = {loadMs: +loadMs.toFixed(2), twoStepMedianMs: +steps.sort((a, b) => a - b)[Math.floor(steps.length / 2)].toFixed(2)};
  }
  console.log(JSON.stringify({notes: n, links: n - 1, timings}));
}
for (const api of [js, wasm]) {
  const input = JSON.stringify(graph(3));
  const first = api.map_load(input); api.map_tick(8);
  assert.ok(api.map_pin(0, 400, 200));
  const pinned = JSON.parse(api.map_tick(8)); assert.deepEqual(pinned.positions.slice(0, 2), [400, 200]);
  assert.ok(api.map_release(0)); assert.notDeepEqual(JSON.parse(api.map_tick(8)).positions.slice(0, 2), [400, 200]);
  assert.ok(!api.map_pin(0, NaN, 0)); assert.ok(!api.map_pin(0, Infinity, 0));
  assert.ok(!api.map_pin(-1, 0, 0)); assert.ok(!api.map_release(100));
  assert.equal(api.map_load(input), first);
  const duplicate = graph(3); duplicate.nodes[1].url = duplicate.nodes[0].url;
  for (const invalid of ['{}', '{bad', JSON.stringify(duplicate), JSON.stringify(graph(10001)), JSON.stringify({...graph(1), edges: new Array(50001).fill({})})]) {
    assert.match(JSON.parse(api.map_load(invalid)).error, /^MAP_(INVALID|LIMIT):/);
    assert.match(JSON.parse(api.map_tick(1)).error, /^MAP_EMPTY:/);
    assert.ok(!api.map_pin(0, 0, 0));
  }
  // Folder context for a shared title reaches the map labels; other notes have none.
  const twins = graph(3); twins.nodes[0].title = twins.nodes[1].title = 'Docker';
  twins.nodes[0].path = 'Tools'; twins.nodes[1].path = 'Cloud';
  assert.deepEqual(JSON.parse(api.map_load(JSON.stringify(twins))).nodes.map(node => node.path), ['Tools', 'Cloud', undefined]);
  assert.deepEqual(JSON.parse(api.map_load('{"nodes":[],"edges":[]}')), {nodes: [], edges: []});
  assert.deepEqual(JSON.parse(api.map_tick(8)), {positions: [], active: false, ticks: 0});
}
console.log('Physics map: JS/WASM GC parity, persistent pins, cooling, explicit limits and fail-closed replacement passed.');
