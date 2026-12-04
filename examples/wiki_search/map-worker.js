import {map_load, map_tick, map_pin, map_release, map_reheat} from './graph-core.js';

// One worker owns one MoonBit simulation. Yield between batches for pointer input.
let timer, loaded = false, mode = 'animated', hidden = false, size = 0;
function stop() { clearTimeout(timer); timer = undefined; }
function frame(steps = 0) {
  const value = JSON.parse(map_tick(steps));
  if (value.error) throw new Error(value.error);
  return value;
}
function send(value) { postMessage({type: 'frame', ...value}); }
function schedule() {
  if (timer !== undefined || !loaded || hidden || mode === 'paused') return;
  timer = setTimeout(() => {
    timer = undefined;
    try {
      const value = frame(size > 2000 ? 1 : mode === 'still' ? 4 : 2);
      if (mode === 'animated' || !value.active) send(value);
      if (value.active) schedule();
    } catch (error) { fail(error); }
  }, mode === 'still' ? 0 : 16);
}
function fail(error) { stop(); loaded = false; postMessage({type: 'error', error: String(error.message || error)}); }
onmessage = ({data}) => {
  try {
    switch (data.type) {
      case 'load': {
        stop(); loaded = false; mode = data.mode; hidden = data.hidden;
        const graph = JSON.parse(map_load(data.source));
        if (graph.error) throw new Error(graph.error);
        loaded = true; size = graph.nodes.length;
        postMessage({type: 'loaded', ...graph});
        send(frame()); schedule(); break;
      }
      case 'state':
        mode = data.mode; hidden = data.hidden;
        stop(); if (data.reheat && loaded) map_reheat(); schedule(); break;
      case 'pin':
        if (loaded && map_pin(data.index, data.x, data.y)) { send(frame()); schedule(); } break;
      case 'release':
        if (loaded && map_release(data.index)) { send(frame()); schedule(); } break;
    }
  } catch (error) { fail(error); }
};
